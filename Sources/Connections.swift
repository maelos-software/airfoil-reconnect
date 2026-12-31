import Darwin

/// Lists a process's AirPlay connections the way lsof does, without starting lsof on every poll.
enum Connections {
    private static let airPlayPort: UInt16 = 7000

    /// The established IPv4 connections of `pid` to AirPlay speakers, nil when they can't be read.
    static func airPlaySessions(of pid: pid_t) -> Set<AirPlaySession>? {
        let stride = MemoryLayout<proc_fdinfo>.stride
        let needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard needed > 0 else { return nil }
        // Room for descriptors opened between the two calls.
        var descriptors = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(needed) / stride + 32)
        let filled = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &descriptors, Int32(descriptors.count * stride))
        guard filled > 0 else { return nil }

        var sessions: Set<AirPlaySession> = []
        for descriptor in descriptors.prefix(Int(filled) / stride)
        where descriptor.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            var info = socket_fdinfo()
            let size = Int32(MemoryLayout<socket_fdinfo>.size)
            guard proc_pidfdinfo(pid, descriptor.proc_fd, PROC_PIDFDSOCKETINFO, &info, size) == size,
                  info.psi.soi_kind == Int32(SOCKINFO_TCP)
            else { continue }
            let tcp = info.psi.soi_proto.pri_tcp
            let ends = tcp.tcpsi_ini
            guard tcp.tcpsi_state == Int32(TSI_S_ESTABLISHED),
                  Int32(ends.insi_vflag) & INI_IPV4 != 0,
                  port(ends.insi_fport) == airPlayPort
            else { continue }
            sessions.insert(AirPlaySession(
                localPort: port(ends.insi_lport),
                address: text(of: ends.insi_faddr.ina_46.i46a_addr4)
            ))
        }
        return sessions
    }

    /// Makes macOS ask for Local Network access now instead of when Airfoil first plays to a speaker on
    /// the Mac's own network. macOS has no call for this, but connecting a UDP socket to a multicast
    /// address counts as using the network and sends nothing.
    /// https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy
    static func requestLocalNetworkAccess() {
        let descriptor = socket(AF_INET, SOCK_DGRAM, 0)
        guard descriptor >= 0 else { return }
        defer { close(descriptor) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = UInt16(5353).bigEndian
        address.sin_addr.s_addr = inet_addr("224.0.0.251")
        withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                _ = connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
    }

    /// The kernel stores a port in network byte order in the low half of an int.
    private static func port(_ raw: Int32) -> UInt16 {
        UInt16(bigEndian: UInt16(truncatingIfNeeded: raw))
    }

    private static func text(of address: in_addr) -> String {
        withUnsafeBytes(of: address.s_addr) { $0.map(String.init).joined(separator: ".") }
    }
}
