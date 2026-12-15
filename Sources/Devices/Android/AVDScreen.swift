import Foundation

/// An AVD's screen as its `config.ini` sets it — `hw.lcd.width` and
/// `hw.lcd.height` in pixels — read without the emulator running, so a
/// tablet is known to be one before it boots.
public enum AVDScreen {
    public static func pixels(inConfig text: String) -> (width: Double, height: Double)? {
        var values: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            values[parts[0].trimmingCharacters(in: .whitespaces)] = parts[1].trimmingCharacters(in: .whitespaces)
        }
        guard let w = values["hw.lcd.width"].flatMap(Double.init),
              let h = values["hw.lcd.height"].flatMap(Double.init), w > 0, h > 0 else { return nil }
        return (w, h)
    }

    public static func pixels(ofAVD avd: String) -> (width: Double, height: Double)? {
        let config = AndroidSDKLocation.avdFolder(named: avd).appendingPathComponent("config.ini")
        return (try? String(contentsOf: config, encoding: .utf8)).flatMap(pixels(inConfig:))
    }

    /// A foldable: its config has a hinge sensor (`hw.sensor.hinge = yes`).
    public static func hasHinge(inConfig text: String) -> Bool {
        AVDImage.value(of: "hw.sensor.hinge", inConfig: text) == "yes"
    }

    public static func hasHinge(ofAVD avd: String) -> Bool {
        let config = AndroidSDKLocation.avdFolder(named: avd).appendingPathComponent("config.ini")
        return (try? String(contentsOf: config, encoding: .utf8)).map(hasHinge(inConfig:)) ?? false
    }
}
