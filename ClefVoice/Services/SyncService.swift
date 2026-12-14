import Foundation
import Combine
import SwiftData
import FirebaseFirestore
/// Keeps the local SwiftData store (the source of truth) and Firestore in step.
///
/// Firestore layout:
///   users/{uid}                          profile fields + updatedAt
///   users/{uid}/sessions/{sessionId}     one document per finished drill
///   users/{uid}/intervalStats/{id}       one document per interval (id like "Perfect_4th")
///
/// Rules of the road:
///  - The app always reads and writes SwiftData. Firestore is a backup and a way to share progress between devices.
///  - On log-in we download, merge (last write wins using `updatedAt`), and upload whatever is newer locally.
///  - After that, profile changes and finished drills are uploaded as they happen.
///  - Firestore's on-device cache is on by default on iOS, so writes made offline are queued and sent automatically later.
@MainActor
final class SyncService: ObservableObject {

    enum Status: Equatable {
        case signedOut
        case syncing
        case synced(Date)
        case offline
        case failed(String)
    }

    @Published private(set) var status: Status = .signedOut

    private typealias BatchWrite = (WriteBatch) throws -> Void

    private let container: ModelContainer
    /// The same context the SwiftUI views use, so @Query screens update right after a merge.
    private var context: ModelContext { container.mainContext }

    private var started = false
    private var currentUID: String?
    private var isMerging = false
    private var pendingWrites = 0
    private var mergeTask: Task<Void, Never>?
    private var observer: NSObjectProtocol?
    /// The profile values we last saved, uploaded, or downloaded. Lets us ignore changes we made ourselves.
    private var lastProfileFingerprint: ProfileFingerprint?

    /// Which account the data on this device belongs to. Used to stop one person's data leaking into another account.
    private static let ownerKey = "clefvoice.syncOwnerUID"
    private var ownerUID: String? {
        get { UserDefaults.standard.string(forKey: SyncService.ownerKey) }
        set { UserDefaults.standard.set(newValue, forKey: SyncService.ownerKey) }
    }

    init(container: ModelContainer) {
        self.container = container
        // DataService posts this after saving a finished drill.
        observer = NotificationCenter.default.addObserver(forName: .practiceSessionRecorded,
                                                          object: nil,
                                                          queue: .main) { [weak self] note in
            let id = note.userInfo?[SyncKeys.sessionID] as? UUID
            let owner = self
            // Posted on the main thread and delivered on .main, so this is safe (same pattern as PreviewPlayer).
            MainActor.assumeIsolated {
                owner?.sessionRecorded(id: id)
            }
        }
    }

    // MARK: Text for the Profile screen

    var statusText: String {
        switch status {
        case .signedOut: return "Not signed in"
        case .syncing: return "Syncing…"
        case .synced(let date): return "Up to date, \(date.formatted(date: .omitted, time: .shortened))"
        case .offline: return "Offline. Changes are saved on this device and will upload later."
        case .failed(let message): return message
        }
    }

    // MARK: Auth changes

    /// AuthService calls this with the signed-in uid, or nil after logging out (and once at launch).
    func userChanged(uid: String?) {
        if started && uid == currentUID { return }
        started = true
        let previousUID = currentUID ?? ownerUID
        currentUID = uid
        mergeTask?.cancel()
        isMerging = false

        guard let uid else {
            // Logged out: clear this device's copy so the next person starts clean.
            // Everything was uploaded to the cloud, so logging back in brings it back.
            if previousUID != nil {
                wipeLocalData()
                ownerUID = nil
            }
            pendingWrites = 0
            status = .signedOut
            return
        }

        if let owner = ownerUID, owner != uid {
            // This device still holds someone else's data (for example the app was closed mid-logout).
            wipeLocalData()
        }
        ownerUID = uid
        startMerge(uid: uid)
    }

    /// Re-run the download and merge (Profile > "Sync now").
    func syncNow() {
        guard let uid = currentUID, !isMerging else { return }
        startMerge(uid: uid)
    }

    /// When the app returns to the foreground: only retry if the last attempt didn't finish.
    func retryIfNeeded() {
        switch status {
        case .offline, .failed: syncNow()
        default: break
        }
    }

    // MARK: Uploading changes as they happen

    /// RootTabView calls this when a profile field changes.
    func profileChanged() {
        guard let profile = fetchAll(UserProfile.self).first else { return }
        let fingerprint = profile.fingerprint
        if fingerprint == lastProfileFingerprint { return }   // our own save or download, not a user change
        lastProfileFingerprint = fingerprint
        profile.updatedAt = Date()
        try? context.save()

        guard let uid = currentUID else { return }   // guest: the new timestamp is enough, we upload at log-in
        let dto = ProfileDTO(profile)
        let ref = userDocument(uid)
        enqueue([{ batch in try batch.setData(from: dto, forDocument: ref) }])
    }

    private func sessionRecorded(id: UUID?) {
        guard let uid = currentUID else { return }
        let userRef = userDocument(uid)
        var writes: [BatchWrite] = []

        if let id, let session = fetchAll(PracticeSession.self).first(where: { $0.id == id }) {
            let dto = SessionDTO(session)
            let ref = userRef.collection("sessions").document(dto.id)
            writes.append { batch in try batch.setData(from: dto, forDocument: ref) }
        }
        for stat in fetchAll(IntervalStat.self) where stat.updatedAt.isNewer(than: .syncEpoch) {
            let dto = IntervalStatDTO(stat)
            let ref = userRef.collection("intervalStats").document(dto.documentID)
            writes.append { batch in try batch.setData(from: dto, forDocument: ref) }
        }
        enqueue(writes)
    }

    /// Sends writes in the background. While offline, Firestore keeps them in its on-device queue
    /// and `commit()` finishes once the phone is back online.
    private func enqueue(_ writes: [BatchWrite]) {
        guard !writes.isEmpty, currentUID != nil else { return }
        pendingWrites += 1
        if !isMerging { status = .syncing }
        Task { [self] in
            do {
                try await commit(writes)
                pendingWrites = max(0, pendingWrites - 1)
                if pendingWrites == 0 && !isMerging { status = .synced(Date()) }
            } catch {
                pendingWrites = max(0, pendingWrites - 1)
                status = statusForError(error)
            }
        }
    }

    // MARK: Download, merge, upload

    private func startMerge(uid: String) {
        isMerging = true
        status = .syncing
        mergeTask?.cancel()
        mergeTask = Task { [self] in
            await mergeWithCloud(uid: uid)
        }
    }

    private func mergeWithCloud(uid: String) async {
        defer { if uid == currentUID { isMerging = false } }
        do {
            let userRef = userDocument(uid)
            // source: .server = only trust the server. When offline these throw, so we never merge
            // against stale cached data (which could later overwrite newer cloud data).
            let profileSnap = try await userRef.getDocument(source: .server)
            let sessionsSnap = try await userRef.collection("sessions").getDocuments(source: .server)
            let statsSnap = try await userRef.collection("intervalStats").getDocuments(source: .server)
            try Task.checkCancellation()
            guard uid == currentUID else { return }

            // Decode strictly: if a cloud document can't be read, stop instead of treating it as missing
            // and uploading local data over it.
            let remoteProfile: ProfileDTO? = profileSnap.exists ? try profileSnap.data(as: ProfileDTO.self) : nil
            let remoteSessions = try sessionsSnap.documents.map { try $0.data(as: SessionDTO.self) }
            let remoteStats = try statsSnap.documents.map { try $0.data(as: IntervalStatDTO.self) }

            var writes: [BatchWrite] = []
            mergeProfile(remote: remoteProfile, userRef: userRef, writes: &writes)
            mergeSessions(remote: remoteSessions, userRef: userRef, writes: &writes)
            mergeStats(remote: remoteStats, userRef: userRef, writes: &writes)
            try context.save()

            try await commit(writes)
            guard uid == currentUID else { return }
            status = pendingWrites > 0 ? .syncing : .synced(Date())
        } catch is CancellationError {
            // A newer sync or a log-out took over.
        } catch {
            guard uid == currentUID else { return }
            status = statusForError(error)
        }
    }

    private func mergeProfile(remote: ProfileDTO?, userRef: DocumentReference, writes: inout [BatchWrite]) {
        guard let profile = fetchAll(UserProfile.self).first else { return }

        // An install from before cloud sync has real settings but no timestamp. Give it one.
        if profile.updatedAt == .syncEpoch && profile.fingerprint != UserProfile().fingerprint {
            profile.updatedAt = Date()
        }

        if let remote {
            if remote.updatedAt.isNewer(than: profile.updatedAt) {
                remote.apply(to: profile)
            } else if profile.updatedAt.isNewer(than: remote.updatedAt) {
                let dto = ProfileDTO(profile)
                writes.append { batch in try batch.setData(from: dto, forDocument: userRef) }
            }
        } else if profile.updatedAt.isNewer(than: .syncEpoch) {
            let dto = ProfileDTO(profile)
            writes.append { batch in try batch.setData(from: dto, forDocument: userRef) }
        }
        lastProfileFingerprint = profile.fingerprint
    }

    /// Sessions never change, so the merge is a simple union by id.
    private func mergeSessions(remote: [SessionDTO], userRef: DocumentReference, writes: inout [BatchWrite]) {
        let local = fetchAll(PracticeSession.self)
        let localIDs = Set(local.map { $0.id })
        var remoteIDs = Set<UUID>()

        for dto in remote {
            guard let uuid = UUID(uuidString: dto.id) else { continue }
            remoteIDs.insert(uuid)
            if !localIDs.contains(uuid), let session = dto.makeSession() {
                context.insert(session)
            }
        }
        for session in local where !remoteIDs.contains(session.id) {
            let dto = SessionDTO(session)
            let ref = userRef.collection("sessions").document(dto.id)
            writes.append { batch in try batch.setData(from: dto, forDocument: ref) }
        }
    }

    private func mergeStats(remote: [IntervalStatDTO], userRef: DocumentReference, writes: inout [BatchWrite]) {
        let local = fetchAll(IntervalStat.self)

        // Rows from before cloud sync have counts but no timestamp. Give them one.
        for stat in local where stat.updatedAt == .syncEpoch && stat.attempts > 0 {
            stat.updatedAt = Date()
        }

        var localByName: [String: IntervalStat] = [:]
        for stat in local { localByName[stat.intervalName] = stat }
        var remoteNames = Set<String>()

        for dto in remote {
            remoteNames.insert(dto.intervalName)
            if let stat = localByName[dto.intervalName] {
                if dto.updatedAt.isNewer(than: stat.updatedAt) {
                    dto.apply(to: stat)
                } else if stat.updatedAt.isNewer(than: dto.updatedAt) {
                    let upload = IntervalStatDTO(stat)
                    let ref = userRef.collection("intervalStats").document(upload.documentID)
                    writes.append { batch in try batch.setData(from: upload, forDocument: ref) }
                }
            } else {
                context.insert(dto.makeStat())
            }
        }
        for stat in local where !remoteNames.contains(stat.intervalName) && stat.updatedAt.isNewer(than: .syncEpoch) {
            let upload = IntervalStatDTO(stat)
            let ref = userRef.collection("intervalStats").document(upload.documentID)
            writes.append { batch in try batch.setData(from: upload, forDocument: ref) }
        }
    }

    // MARK: Helpers

    private func userDocument(_ uid: String) -> DocumentReference {
        Firestore.firestore().collection("users").document(uid)
    }

    private func fetchAll<T: PersistentModel>(_ type: T.Type) -> [T] {
        (try? context.fetch(FetchDescriptor<T>())) ?? []
    }

    /// Firestore allows 500 writes per batch; we stay well under that.
    private func commit(_ writes: [BatchWrite]) async throws {
        let db = Firestore.firestore()
        var start = 0
        while start < writes.count {
            let end = min(start + 400, writes.count)
            let batch = db.batch()
            for write in writes[start..<end] {
                try write(batch)
            }
            try await batch.commit()
            start = end
        }
    }

    private func statusForError(_ error: Error) -> Status {
        print("Sync error: \(error)")
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain { return .offline }
        if ns.domain == "FIRFirestoreErrorDomain" {
            if ns.code == 14 { return .offline }   // unavailable
            if ns.code == 7 {                      // permission denied
                return .failed("Cloud sync was blocked by the Firestore rules. Publish the rules from FIREBASE_SETUP.md.")
            }
            return .failed("Cloud sync didn't finish (Firestore code \(ns.code)). Tap Sync now to try again.")
        }
        return .failed("Sync didn't finish. Tap Sync now to try again.")
    }

    /// Clears sessions and resets the profile and stats in place (the objects stay alive, so open screens don't break).
    private func wipeLocalData() {
        for session in fetchAll(PracticeSession.self) {
            context.delete(session)
        }
        for stat in fetchAll(IntervalStat.self) {
            stat.attempts = 0
            stat.hits = 0
            stat.updatedAt = .syncEpoch
        }
        if let profile = fetchAll(UserProfile.self).first {
            ProfileDTO(UserProfile()).apply(to: profile)   // a blank profile has the factory defaults
            profile.updatedAt = .syncEpoch
            lastProfileFingerprint = profile.fingerprint
        }
        try? context.save()
    }
}
