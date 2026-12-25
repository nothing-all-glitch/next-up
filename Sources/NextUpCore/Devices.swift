import Foundation

/// A headset or phone that adb can see.
public struct Device: Equatable, Sendable {
    public enum Link: Equatable, Sendable { case cable, wifi }
    public var name: String
    /// Unknown until the device allows this Mac, because adb doesn't say before that what it is.
    public var place: Place?
    public var link: Link
    /// False while the device still asks you to allow this Mac, or doesn't respond.
    public var ready: Bool
    public init(name: String, place: Place?, link: Link, ready: Bool) { self.name = name; self.place = place; self.link = link; self.ready = ready }
}

public enum DeviceState: Equatable, Sendable {
    case unknown, seen([Device])
}

/// Asks a running adb server what is connected, over its local port. The `adb` command itself would start a server when
/// there is none, and stopping or starting one disturbs whatever is using it.
public actor DeviceReader {
    private let port: UInt16
    private let names: [String: String]
    public init(port: UInt16 = 5037, names: [String: String] = Store.names()) { self.port = port; self.names = names }

    public func read() -> DeviceState {
        guard let text = ask("host:devices-l") else { return .unknown }
        return .seen(Self.parse(text, names: names))
    }

    /// The Quest can be listed twice, by cable and by Wi-Fi. That is one headset.
    static func parse(_ text: String, names: [String: String]) -> [Device] {
        var out: [Device] = []
        for line in text.split(separator: "\n") {
            let words = line.split(separator: " ").map(String.init)
            guard words.count > 1, !words[0].hasPrefix("emulator-") else { continue }
            let model = words.first { $0.hasPrefix("model:") }.map { String($0.dropFirst(6)) } ?? ""
            let name = names[model] ?? (model.isEmpty ? "Device" : model.replacing("_", with: " "))
            let headset = model.hasPrefix("Quest") || model.contains("Oculus")
            let wifi = words[0].contains(":") || words[0].contains("._adb")
            let d = Device(name: name, place: headset ? .headset : model.isEmpty ? nil : .phone, link: wifi ? .wifi : .cable, ready: words[1] == "device")
            guard let i = out.firstIndex(where: { $0.name == name && $0.place == d.place }) else { out.append(d); continue }
            if (d.ready && !out[i].ready) || (d.ready == out[i].ready && d.link == .cable) { out[i] = d }
        }
        return out
    }

    private func ask(_ request: String) -> String? {
        let s = socket(AF_INET, SOCK_STREAM, 0)
        guard s >= 0 else { return nil }
        defer { close(s) }
        var wait = timeval(tv_sec: 1, tv_usec: 0), on: Int32 = 1
        setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(s, SOL_SOCKET, SO_SNDTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var a = sockaddr_in()
        a.sin_family = sa_family_t(AF_INET)
        a.sin_port = port.bigEndian
        a.sin_addr.s_addr = inet_addr("127.0.0.1")
        let up = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        guard up == 0 else { return nil }
        let message = String(format: "%04x", request.utf8.count) + request
        guard send(s, message, message.utf8.count, 0) == message.utf8.count, take(s, 4) == "OKAY",
              let n = take(s, 4).flatMap({ Int($0, radix: 16) }) else { return nil }
        return n == 0 ? "" : take(s, n)
    }

    private func take(_ s: Int32, _ count: Int) -> String? {
        var data = [UInt8](repeating: 0, count: count), got = 0
        while got < count {
            let n = data.withUnsafeMutableBytes { recv(s, $0.baseAddress! + got, count - got, 0) }
            guard n > 0 else { return nil }
            got += n
        }
        return String(decoding: data, as: UTF8.self)
    }
}
