import BaguetteDevice
import Foundation

/// This Mac's kind and variant changes, the source of truth for them: kept in
/// `kind-changes.json` beside setup's change log, so a restart of Baguette or
/// of the pool loses none.
///
/// A kind change is queued (`pending`) and started once its device is free
/// (off, no live copies); one change runs at a time on this Mac, under the
/// `.kind.lock` that `setup.sh make-template`/`make-fixed` take too. A variant
/// change (an Android type's slim AVD made, or one of its AVDs removed) is
/// queued the same way and covers every AVD of the type. A device has at most
/// one active change: the same change asked again answers the same job, any
/// other is refused. A change running when Baguette
/// stopped is `interrupted`; its device stays marked until a change for it is
/// asked again. Each change that succeeds is appended to setup's log.
final class KindJobs: @unchecked Sendable {
    enum State: String, Codable { case pending, running, done, failed, cancelled, interrupted }

    struct Job: Codable, Equatable {
        let id: String
        let device: String
        /// `template`, `fixed`, `make slim`, `remove full`, …
        let to: String
        /// A kind change rather than a variant change.
        let kind: Bool
        /// The other devices a variant change keeps: the type's full and slim AVDs.
        var covers: [String]? = nil
        var state: State
        /// Why a pending change hasn't started: `booted`, `live_copies`, `mac_busy`, `setup`.
        var waiting: String?
        var error: String?
        let createdAt: Date
        var startedAt: Date?
        var endedAt: Date?

        var active: Bool { state == .pending || state == .running }

        func touches(_ id: String) -> Bool { device == id || (covers ?? []).contains(id) }

        var listing: [String: Any] {
            var result: [String: Any] = ["id": id, "device": device, "to": to, "state": state.rawValue,
                                         "createdAt": Self.ms(createdAt)]
            if let waiting { result["waiting"] = waiting }
            if let error { result["error"] = error }
            if let startedAt { result["startedAt"] = Self.ms(startedAt) }
            if let endedAt { result["endedAt"] = Self.ms(endedAt) }
            return result
        }

        /// What the listings say of a device with this change: `{job, to, state, waiting?}`.
        var mark: [String: Any] {
            var result: [String: Any] = ["job": id, "to": to, "state": state.rawValue]
            if let waiting { result["waiting"] = waiting }
            return result
        }

        private static func ms(_ date: Date) -> Int { Int(date.timeIntervalSince1970 * 1000) }
    }

    enum Start: Equatable {
        case started(String)
        case already
        case unknown
        case refused(KindRefusal, String)
    }

    enum Cancel: Equatable { case cancelled, unknown, running, ended }

    /// Plan refusals that only mean "not free yet": the change waits.
    private static let waits: [KindRefusal: String] = [.booted: "booted", .liveCopies: "live_copies", .busy: "mac_busy"]
    private static let kept: TimeInterval = 3600

    private let changes: any KindChanges
    private let variants: any VariantChanges
    private let log: URL
    private let run: @Sendable (@escaping @Sendable () -> Void) -> Void
    private let now: @Sendable () -> Date
    private let pid: Int32
    private let alive: @Sendable (Int32) -> Bool
    private let started: @Sendable (Int32) -> Date?
    private let background: @Sendable (@escaping @Sendable () -> Void) -> Void
    private let lock = NSLock()
    /// Serializes `pump`, so only it starts a change and never two at once.
    private let pumping = NSRecursiveLock()
    private var jobs: [String: Job] = [:]
    /// Devices an erase or boot here is using; a change waits for them.
    private var inUse: [String: Int] = [:]
    private var ticking = false

    init(changes: any KindChanges,
         variants: any VariantChanges = CombinedVariantChanges([]),
         log: URL = KindJobs.defaultLog(),
         run: @escaping @Sendable (@escaping @Sendable () -> Void) -> Void = { work in Thread.detachNewThread(work) },
         now: @escaping @Sendable () -> Date = Date.init,
         pid: Int32 = ProcessInfo.processInfo.processIdentifier,
         alive: @escaping @Sendable (Int32) -> Bool = { kill($0, 0) == 0 },
         started: @escaping @Sendable (Int32) -> Date? = KindJobs.processStart,
         background: @escaping @Sendable (@escaping @Sendable () -> Void) -> Void = { $0() }) {
        self.changes = changes
        self.variants = variants
        self.log = log
        self.run = run
        self.now = now
        self.pid = pid
        self.alive = alive
        self.started = started
        self.background = background
        load()
    }

    static func defaultLog(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let path = environment["BAGUETTE_CHANGE_LOG"] { return URL(fileURLWithPath: path) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("simmer-variety/changes.log")
    }

    private var folder: URL { log.deletingLastPathComponent() }
    var stateFile: URL { folder.appendingPathComponent("kind-changes.json") }
    /// A directory, made atomically; `pid` inside names its holder. setup.sh takes it the same way.
    var lockDir: URL { folder.appendingPathComponent(".kind.lock") }

    // MARK: Asking

    func job(_ id: String) -> Job? { lock.withLock { jobs[id] } }

    /// The active or interrupted kind change of each device that has one.
    func marks() -> [String: [String: Any]] { marks(kind: true) }

    /// The active or interrupted variant change of each AVD of a type that has one.
    func variantMarks() -> [String: [String: Any]] { marks(kind: false) }

    private func marks(kind: Bool) -> [String: [String: Any]] {
        lock.withLock {
            var result: [String: [String: Any]] = [:]
            for job in jobs.values where job.kind == kind && (job.active || job.state == .interrupted) {
                for id in [job.device] + (job.covers ?? []) { result[id] = job.mark }
            }
            return result
        }
    }

    func start(_ device: String, to target: DeviceKindTarget) -> Start {
        // Making a type fixed removes its slim AVD too.
        let covers = target == .fixed ? variants.variants(of: device).filter { $0 != device } : []
        return queue(device, to: target.rawValue, kind: true, covers: covers.isEmpty ? nil : covers,
                     outcome: changes.plan(device, to: target))
    }

    func start(_ device: String, variant action: VariantAction) -> Start {
        let covers = variants.variants(of: device).filter { $0 != device }
        return queue(device, to: action.label, kind: false, covers: covers.isEmpty ? nil : covers,
                     outcome: variants.plan(device, action))
    }

    /// Queues a change whose plan is `outcome` now: refusals that only mean "not free yet" wait.
    private func queue(_ device: String, to: String, kind: Bool, covers: [String]?, outcome: KindPlanOutcome) -> Start {
        let ids = [device] + (covers ?? [])
        let result: Start = lock.withLock {
            expire()
            if let active = jobs.values.first(where: { job in job.active && ids.contains(where: job.touches) }) {
                return active.device == device && active.to == to ? .started(active.id)
                    : .refused(.changing, "\(active.device) is already being changed: \(active.to)")
            }
            var waiting: String?
            let superseded = { self.jobs = self.jobs.filter { !($0.value.kind == kind && ids.contains(where: $0.value.touches) && $0.value.state == .interrupted) } }
            switch outcome {
            case .already:
                superseded()
                save()
                return .already
            case .unknown: return .unknown
            case .refused(let code, let message):
                guard let reason = Self.waits[code] else { return .refused(code, message) }
                waiting = reason
            case .plan: break
            }
            superseded()
            let id = UUID().uuidString.lowercased()
            jobs[id] = Job(id: id, device: device, to: to, kind: kind, covers: covers, state: .pending, waiting: waiting,
                           error: nil, createdAt: now(), startedAt: nil, endedAt: nil)
            save()
            return .started(id)
        }
        if case .started = result { background { [self] in pump() } }
        return result
    }

    /// Only a pending change can be cancelled; a running one finishes.
    func cancel(_ id: String) -> Cancel {
        lock.withLock {
            guard let job = jobs[id] else { return .unknown }
            switch job.state {
            case .running: return .running
            case .cancelled: return .cancelled
            case .done, .failed, .interrupted: return .ended
            case .pending:
                jobs[id]?.state = .cancelled
                jobs[id]?.waiting = nil
                jobs[id]?.endedAt = now()
                save()
                return .cancelled
            }
        }
    }

    /// Whether a change runs on, or waits for, `device`: its copies aren't made meanwhile.
    func changing(_ device: String) -> Bool {
        lock.withLock { jobs.values.contains { $0.touches(device) && $0.active } }
    }

    /// Runs `work` (an erase, a boot) on `device` unless a change of it is running;
    /// a pending change waits until it ends.
    func using<T>(_ device: String, _ work: () async -> T) async -> T? {
        let free: Bool = lock.withLock {
            guard !jobs.values.contains(where: { $0.touches(device) && $0.state == .running }) else { return false }
            inUse[device, default: 0] += 1
            return true
        }
        guard free else { return nil }
        defer { lock.withLock { inUse[device] = (inUse[device] ?? 1) > 1 ? inUse[device]! - 1 : nil } }
        return await work()
    }

    // MARK: Running

    /// Checks pending changes every few seconds: a device's lease ends, its copies go.
    func startTicking(every interval: TimeInterval = 5) {
        let first: Bool = lock.withLock { defer { ticking = true }; return !ticking }
        guard first else { return }
        Thread.detachNewThread { [self] in
            while true {
                Thread.sleep(forTimeInterval: interval)
                pump()
            }
        }
    }

    /// Starts the oldest pending change whose device is free, if nothing runs here.
    func pump() {
        pumping.lock()
        defer { pumping.unlock() }
        let pending: [Job] = lock.withLock {
            jobs.values.filter { $0.state == .pending }.sorted { $0.createdAt < $1.createdAt }
        }
        guard !pending.isEmpty else { return }
        if let busy = busyReason() {
            note(pending, waiting: busy.hasPrefix("setup") ? "setup" : "mac_busy")
            return
        }
        for job in pending {
            guard let outcome = plan(job) else { continue }
            if used(job) { note([job], waiting: "booted"); continue }
            switch outcome {
            case .plan(let plan):
                if begin(job, plan) == .inUse { note([job], waiting: "booted"); continue }
                return
            case .already: end(job.id, .done, nil)
            case .unknown: end(job.id, .failed, "\(job.device) is no longer on this Mac")
            case .refused(let code, let message):
                if let reason = Self.waits[code] { note([job], waiting: reason) } else { end(job.id, .failed, "\(code.rawValue): \(message)") }
            }
        }
    }

    private func plan(_ job: Job) -> KindPlanOutcome? {
        if job.kind { return DeviceKindTarget(rawValue: job.to).map { changes.plan(job.device, to: $0) } }
        return VariantAction(label: job.to).map { variants.plan(job.device, $0) }
    }

    /// Why nothing can start now: a change running here, or setup holding the lock.
    private func busyReason() -> String? {
        if lock.withLock({ jobs.values.contains { $0.state == .running } }) { return "another change is running on this Mac" }
        if let holder = lockHolder(), held(by: holder) { return "setup.sh is changing a device on this Mac (pid \(holder))" }
        return nil
    }

    private func used(_ job: Job) -> Bool {
        lock.withLock { ([job.device] + (job.covers ?? [])).contains { inUse[$0] != nil } }
    }

    private enum Begun { case started, locked, inUse }

    /// Marks the change running only while nothing uses its devices, in the hold that checks.
    private func begin(_ job: Job, _ plan: KindChangePlan) -> Begun {
        let id = job.id
        guard takeLock() else {
            lock.withLock { jobs[id]?.waiting = "setup"; save() }
            return .locked
        }
        let free: Bool = lock.withLock {
            guard !([job.device] + (job.covers ?? [])).contains(where: { inUse[$0] != nil }) else { return false }
            jobs[id]?.state = .running
            jobs[id]?.waiting = nil
            jobs[id]?.startedAt = now()
            save()
            return true
        }
        guard free else { releaseLock(); return .inUse }
        run { [self] in
            do {
                let line = try plan.run()
                record(line, scope: plan.scope)
                end(id, .done, nil)
            } catch {
                end(id, .failed, String(describing: error))
            }
            releaseLock()
            pump()
        }
        return .started
    }

    private func end(_ id: String, _ state: State, _ error: String?) {
        lock.withLock {
            jobs[id]?.state = state
            jobs[id]?.error = error
            jobs[id]?.waiting = nil
            jobs[id]?.endedAt = now()
            save()
        }
    }

    private func note(_ pending: [Job], waiting: String) {
        lock.withLock {
            var changed = false
            for job in pending where jobs[job.id]?.waiting != waiting { jobs[job.id]?.waiting = waiting; changed = true }
            if changed { save() }
        }
    }

    // MARK: The lock setup shares

    /// Seconds setup may hold the lock before writing its pid.
    private static let pidGrace: TimeInterval = 30

    /// The lock's holder: `0` when it has none and is stale; `-1` when setup took it and is writing its pid.
    private func lockHolder() -> Int32? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: lockDir.path) else { return nil }
        let text = (try? String(contentsOf: lockDir.appendingPathComponent("pid"), encoding: .utf8)) ?? ""
        if let holder = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)) { return holder }
        return now().timeIntervalSince(lockMade(lockDir)) < Self.pidGrace ? -1 : 0
    }

    private func lockMade(_ url: URL) -> Date {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date ?? .distantPast
    }

    /// A live pid holds the lock only if its process began before the pid was written: a later one reuses the pid.
    private func held(by holder: Int32) -> Bool {
        if holder == -1 { return true }
        guard holder > 0, holder != pid, alive(holder) else { return false }
        guard let began = started(holder) else { return true }
        return began <= lockMade(lockDir.appendingPathComponent("pid")).addingTimeInterval(1)
    }

    /// When process `pid` started, from the kernel; `nil` when it can't tell.
    static func processStart(_ pid: Int32) -> Date? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let start = info.kp_proc.p_un.__p_starttime
        return Date(timeIntervalSince1970: TimeInterval(start.tv_sec) + TimeInterval(start.tv_usec) / 1_000_000)
    }

    /// Takes `.kind.lock`, or clears it first when its holder has died.
    private func takeLock() -> Bool {
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        for _ in 0..<2 {
            if (try? fm.createDirectory(at: lockDir, withIntermediateDirectories: false)) != nil {
                try? Data("\(pid)\n".utf8).write(to: lockDir.appendingPathComponent("pid"))
                return true
            }
            guard let holder = lockHolder(), !held(by: holder) else { return false }
            try? fm.removeItem(at: lockDir)
        }
        return false
    }

    private func releaseLock() {
        if lockHolder() == pid { try? FileManager.default.removeItem(at: lockDir) }
    }

    // MARK: Kept on disk

    private func load() {
        guard let data = try? Data(contentsOf: stateFile) else { return }
        guard let saved = try? JSONDecoder.kinds.decode([Job].self, from: data) else {
            let aside = folder.appendingPathComponent("kind-changes.json.corrupt-\(Int(now().timeIntervalSince1970))")
            try? FileManager.default.moveItem(at: stateFile, to: aside)
            FileHandle.standardError.write(Data("baguette: \(stateFile.path) is unreadable; kept as \(aside.lastPathComponent)\n".utf8))
            return
        }
        for var job in saved {
            if job.state == .running {
                job.state = .interrupted
                job.error = "Baguette stopped during the change; the device may be half changed. Ask for it again."
                job.endedAt = now()
            }
            jobs[job.id] = job
        }
        releaseLock()
        expire()
        save()
    }

    /// Drops ended changes after an hour; interrupted ones stay until superseded.
    private func expire() {
        let cutoff = now().addingTimeInterval(-Self.kept)
        jobs = jobs.filter { $0.value.active || $0.value.state == .interrupted || ($0.value.endedAt ?? .distantFuture) > cutoff }
    }

    /// Caller holds `lock`.
    private func save() {
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let list = jobs.values.sorted { $0.createdAt < $1.createdAt }
        guard let data = try? JSONEncoder.kinds.encode(list) else { return }
        try? data.write(to: stateFile, options: .atomic)
    }

    /// `<time> <line> src=baguette scope=<scope>`: setup's format, so
    /// `setup.sh variety-revert` and a reader of the log see one history.
    private func record(_ line: String, scope: String) {
        let stamp = ISO8601DateFormatter().string(from: now())
        let entry = "\(stamp) \(line) src=baguette scope=\(scope)\n"
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        if !fm.fileExists(atPath: log.path) { fm.createFile(atPath: log.path, contents: nil) }
        guard let handle = try? FileHandle(forWritingTo: log) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Data(entry.utf8))
    }

    // MARK: Listings

    /// Adds `kindChange` and `variantChange` to each item (`udid` or `id`) that has one, in every named list.
    func annotate(_ json: String, list keys: String...) -> String {
        let marks = marks(), variantMarks = variantMarks()
        guard !marks.isEmpty || !variantMarks.isEmpty, var object = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] else { return json }
        var changed = false
        for key in keys {
            guard let items = object[key] as? [[String: Any]] else { continue }
            changed = true
            object[key] = items.map { item in
                guard let id = (item["udid"] ?? item["id"]) as? String else { return item }
                var marked = item
                if let mark = marks[id] { marked["kindChange"] = mark }
                if let mark = variantMarks[id] { marked["variantChange"] = mark }
                return marked
            }
        }
        guard changed else { return json }
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return json }
        return String(decoding: data, as: UTF8.self)
    }
}

private extension JSONEncoder {
    static var kinds: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .millisecondsSince1970
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }
}

private extension JSONDecoder {
    static var kinds: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .millisecondsSince1970
        return d
    }
}
