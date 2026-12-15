import Foundation

private let chinese: Bool = {
    if CommandLine.arguments.contains("--en") { return false }
    if CommandLine.arguments.contains("--zh") { return true }
    return Locale.preferredLanguages.first?.hasPrefix("zh") == true
}()

func localized(_ zh: @autoclosure () -> String, _ en: @autoclosure () -> String) -> String {
    chinese ? zh() : en()
}
