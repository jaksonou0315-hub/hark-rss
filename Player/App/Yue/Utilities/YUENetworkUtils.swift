// 来自「书斋」，合并进「阅」（2026-12-13）
import Foundation
import Darwin

enum YUENetworkUtils {
    /// Wi-Fi（en0）的 IPv4 地址；没有则尝试其他 en* 接口；都没有返回 nil
    static func wifiIPv4Address() -> String? {
        let all = ipv4Addresses()
        if let en0 = all.first(where: { $0.interface == "en0" }) { return en0.address }
        return all.first(where: { $0.interface.hasPrefix("en") })?.address
    }

    /// 所有非回环 IPv4 地址
    static func ipv4Addresses() -> [(interface: String, address: String)] {
        var result: [(interface: String, address: String)] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return result }
        defer { freeifaddrs(ifaddr) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = ptr {
            let flags = Int32(cur.pointee.ifa_flags)
            if let sa = cur.pointee.ifa_addr,
               sa.pointee.sa_family == UInt8(AF_INET),
               (flags & IFF_UP) != 0,
               (flags & IFF_LOOPBACK) == 0 {
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let rc = getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count),
                                     nil, 0, NI_NUMERICHOST)
                if rc == 0 {
                    let name = String(cString: cur.pointee.ifa_name)
                    result.append((interface: name, address: String(cString: host)))
                }
            }
            ptr = cur.pointee.ifa_next
        }
        return result
    }
}
