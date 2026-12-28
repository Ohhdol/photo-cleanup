import Foundation

/// The app speaks Korean when that is the Mac's first language, and English otherwise.
public let isKorean = Locale.preferredLanguages.first?.hasPrefix("ko") ?? false
public func tr(_ en: String, _ ko: String) -> String { isKorean ? ko : en }
/// "1 photo", "12 photos", "12장"
public func nPhotos(_ n: Int) -> String { tr("\(n.formatted()) photo\(n == 1 ? "" : "s")", "\(n.formatted())장") }
public func nGroups(_ n: Int) -> String { tr("\(n.formatted()) group\(n == 1 ? "" : "s")", "\(n.formatted())묶음") }
