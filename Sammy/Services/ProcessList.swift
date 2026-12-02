import Darwin
import Foundation

/// Every process running, read straight from the kernel: who started it, its program, and,
/// for your own processes, the CPU time and memory it has used. Other users' processes (root's,
/// mostly) show no CPU or memory, since macOS only tells their owner.
nonisolated enum ProcessList {
    struct Sample: Hashable, Sendable {
        var pid: pid_t
        var parent: pid_t
        var uid: uid_t
        var name: String
        /// The program's path, when macOS says.
        var path: String?
        var started: Date?
        /// CPU time used so far, in nanoseconds.
        var cpuTime: UInt64?
        /// Memory in use, the way Activity Monitor counts it.
        var memory: UInt64?
    }

    static func read() -> [Sample] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        let found = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        var samples: [Sample] = []
        for pid in pids.prefix(Int(max(found, 0))) where pid > 0 {
            let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
            let path = length > 0 ? String(decoding: buffer.prefix(Int(length)), as: UTF8.self) : nil
            var sample: Sample
            var info = proc_bsdinfo()
            var short = proc_bsdshortinfo()
            if proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) == Int32(MemoryLayout<proc_bsdinfo>.size) {
                let name = withUnsafeBytes(of: info.pbi_name) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
                sample = Sample(pid: pid, parent: pid_t(info.pbi_ppid), uid: info.pbi_uid,
                                name: path.map { ($0 as NSString).lastPathComponent } ?? name, path: path,
                                started: Date(timeIntervalSince1970: TimeInterval(info.pbi_start_tvsec) + TimeInterval(info.pbi_start_tvusec) / 1_000_000))
            } else if proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &short, Int32(MemoryLayout<proc_bsdshortinfo>.size)) == Int32(MemoryLayout<proc_bsdshortinfo>.size) {
                // Other users' processes only give the short form.
                let name = withUnsafeBytes(of: short.pbsi_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
                sample = Sample(pid: pid, parent: pid_t(short.pbsi_ppid), uid: short.pbsi_uid,
                                name: path.map { ($0 as NSString).lastPathComponent } ?? name, path: path)
            } else {
                continue
            }
            var usage = rusage_info_v4()
            let read = withUnsafeMutablePointer(to: &usage) { pointer in
                pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
            }
            if read == 0 {
                // Apple silicon counts CPU time in machine ticks.
                let ticks = usage.ri_user_time + usage.ri_system_time
                sample.cpuTime = ticks * UInt64(timebase.numer) / UInt64(max(timebase.denom, 1))
                sample.memory = usage.ri_phys_footprint
            }
            samples.append(sample)
        }
        return samples
    }

    /// Bytes each process has received and sent, from `nettop -P -L 1 -x -J bytes_in,bytes_out`,
    /// whose lines read "Safari.512,1234,567,".
    static func network(fromNettop text: String) -> [pid_t: (received: UInt64, sent: UInt64)] {
        var totals: [pid_t: (received: UInt64, sent: UInt64)] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: ",", omittingEmptySubsequences: false)
            guard fields.count >= 3, let dot = fields[0].lastIndex(of: "."),
                  let pid = pid_t(fields[0][fields[0].index(after: dot)...]),
                  let received = UInt64(fields[1]), let sent = UInt64(fields[2]) else { continue }
            totals[pid] = (received, sent)
        }
        return totals
    }

    /// The name of the account `uid` belongs to.
    static func userName(_ uid: uid_t) -> String {
        guard let entry = getpwuid(uid), let name = entry.pointee.pw_name else { return String(uid) }
        return String(cString: name)
    }
}
