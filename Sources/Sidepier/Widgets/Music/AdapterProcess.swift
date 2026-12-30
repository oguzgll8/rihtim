import Foundation

/// Runs /usr/bin/perl for the music adapter WITHOUT Sidepier's permissions. macOS normally lets a child
/// process use its parent app's permissions (Desktop, Calendar…), and perl runs whatever PERL5OPT or a
/// changed script in the app folder tells it to. So the child is started as "responsible for itself";
/// if macOS can't do that, it isn't started at all.
final class AdapterProcess {
    enum Failure: Error { case cannotDisclaim, spawn(Int32) }

    private typealias SetDisclaim = @convention(c) (UnsafeMutablePointer<posix_spawnattr_t?>, Int32) -> Int32
    private static let setDisclaim: SetDisclaim? =
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_spawnattrs_setdisclaim")   // -2: RTLD_DEFAULT
            .map { unsafeBitCast($0, to: SetDisclaim.self) }

    private let pid: pid_t
    /// Keeps our reading end open as long as the process is in use.
    private let output: Pipe?
    private let lock = NSLock()
    private var running = true

    /// Our copies of the pipes' child ends are closed. `onExit` gets the exit status (128+signal if it was
    /// killed) on a background thread.
    init(_ arguments: [String], stdin: Pipe? = nil, stdout: Pipe? = nil, onExit: @escaping (AdapterProcess, Int32) -> Void = { _, _ in }) throws {
        var attr: posix_spawnattr_t?
        var files: posix_spawn_file_actions_t?
        posix_spawnattr_init(&attr)
        posix_spawn_file_actions_init(&files)
        defer { posix_spawnattr_destroy(&attr); posix_spawn_file_actions_destroy(&files) }
        guard let setDisclaim = Self.setDisclaim, setDisclaim(&attr, 1) == 0 else { throw Failure.cannotDisclaim }

        // Like Foundation's Process: default signals, and no open file of ours except the three below.
        var all = sigset_t(), none = sigset_t()
        sigfillset(&all)
        sigemptyset(&none)
        posix_spawnattr_setsigdefault(&attr, &all)
        posix_spawnattr_setsigmask(&attr, &none)
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))
        if let stdin { posix_spawn_file_actions_adddup2(&files, stdin.fileHandleForReading.fileDescriptor, 0) }
        else { posix_spawn_file_actions_addopen(&files, 0, "/dev/null", O_RDONLY, 0) }
        if let stdout { posix_spawn_file_actions_adddup2(&files, stdout.fileHandleForWriting.fileDescriptor, 1) }
        else { posix_spawn_file_actions_addopen(&files, 1, "/dev/null", O_WRONLY, 0) }
        posix_spawn_file_actions_addopen(&files, 2, "/dev/null", O_WRONLY, 0)

        var argv = (["/usr/bin/perl"] + arguments).map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        var child: pid_t = 0
        let error = posix_spawn(&child, "/usr/bin/perl", &files, &attr, &argv, environ)
        try? stdin?.fileHandleForReading.close()
        try? stdout?.fileHandleForWriting.close()
        guard error == 0 else { throw Failure.spawn(error) }
        pid = child
        output = stdout

        Thread.detachNewThread { [self] in
            // Wait without reaping first, so `terminate` can never hit a reused pid.
            var info = siginfo_t()
            while waitid(P_PID, id_t(child), &info, WEXITED | WNOWAIT) == -1 && errno == EINTR {}
            var status: Int32 = 0
            lock.withLock {
                while waitpid(child, &status, 0) == -1 && errno == EINTR {}
                running = false
            }
            let signal = status & 0x7f
            onExit(self, signal == 0 ? (status >> 8) & 0xff : 128 + signal)
        }
    }

    func terminate() {
        lock.withLock { if running { kill(pid, SIGTERM) } }
    }
}
