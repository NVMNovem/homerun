import Foundation

/// Takes token-shaped strings out of text that leaves Homerun, such as a log an AI agent reads over
/// `homerun mcp`. Homerun never logs a credential itself, but a job can print anything to its
/// runner's console. A last line of defence: it knows shapes, not secrets.
public enum SecretScrubber {
    public static let mark = "<redacted>"

    /// Pattern and replacement, in order: the broadest shape comes last.
    private static let rules: [(pattern: String, replacement: String)] = [
        // Private keys, also when the text ends before the key does.
        (#"(?s)-----BEGIN [A-Z ]*PRIVATE KEY-----.*?(?:-----END [A-Z ]*PRIVATE KEY-----|\z)"#, mark),
        // GitHub: classic, OAuth, app user, installation and refresh tokens, fine-grained tokens.
        (#"\bgh[pousr]_[A-Za-z0-9_.\-]{16,}"#, mark),
        (#"\bgithub_pat_[A-Za-z0-9_]{16,}"#, mark),
        // JSON in base64: JSON Web Tokens and the runner's JIT config.
        (#"\beyJ[A-Za-z0-9+/_\-]{16,}={0,2}(?:\.[A-Za-z0-9_\-]*)*"#, mark),
        (#"\b(?:AKIA|ASIA)[A-Z0-9]{16}\b"#, mark),
        (#"\bsk-[A-Za-z0-9_\-]{20,}"#, mark),
        (#"\bxox[abeoprs]-[A-Za-z0-9\-]{10,}"#, mark),
        // https://user:password@host
        (#"(?i)\b([a-z][a-z0-9+.\-]*://)[^\s/@"']+@"#, "$1\(mark)@"),
        (#"(?i)\b(bearer|basic)\s+[A-Za-z0-9._~+/=\-]{8,}"#, "$1 \(mark)"),
        // TOKEN=…, "api_key": "…", client-secret: …
        (#"(?i)\b([a-z0-9_\-]*(?:token|secret|password|passwd|api[_\-]?key|private[_\-]?key)[a-z0-9_\-]*["']?\s*[=:]\s*["']?)[^\s"'<,;]{8,}"#, "$1\(mark)"),
        // A line of a key whose BEGIN line is not in the text (a log's last lines).
        (#"(?m)(?<![A-Za-z0-9+/])(?=[a-z0-9+/]*[A-Z])[A-Za-z0-9+/]{60,}={0,2}(?![A-Za-z0-9+/._-])"#, mark),
    ]

    public static func scrub(_ text: String) -> String {
        rules.reduce(text) { text, rule in
            text.replacingOccurrences(of: rule.pattern, with: rule.replacement, options: .regularExpression)
        }
    }
}
