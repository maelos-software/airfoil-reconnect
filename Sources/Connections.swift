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

    /// Whether `address` is on a network this Mac is directly attached to. macOS asks the user before
    /// it lets a program contact such an address, but not one that is reached through a router.
    static func isOnOwnNetwork(_ address: String) -> Bool {
        var target = in_addr()
        guard inet_pton(AF_INET, address, &target) == 1 else { return false }
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return false }
        defer { freeifaddrs(first) }
        var next = first
        while let interface = next?.pointee {
            next = interface.ifa_next
            guard interface.ifa_flags & UInt32(IFF_BROADCAST) != 0,
                  let own = ipv4(interface.ifa_addr),
                  let mask = ipv4(interface.ifa_netmask)
            else { continue }
            if own & mask == target.s_addr & mask { return true }
        }
        return false
    }

    private static func ipv4(_ address: UnsafeMutablePointer<sockaddr>?) -> in_addr_t? {
        guard let address, address.pointee.sa_family == sa_family_t(AF_INET) else { return nil }
        return address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
    }

    /// The kernel stores a port in network byte order in the low half of an int.
    private static func port(_ raw: Int32) -> UInt16 {
        UInt16(bigEndian: UInt16(truncatingIfNeeded: raw))
    }

    private static func text(of address: in_addr) -> String {
        withUnsafeBytes(of: address.s_addr) { $0.map(String.init).joined(separator: ".") }
    }
}
