import Foundation

/// The agent's `web_search` tool. DuckDuckGo's HTML endpoint needs no API key
/// or account — it fits the BYO / zero-setup model and keeps the one
/// network-touching tool simple. Synchronous (the tool loop runs off-main and
/// blocks on a semaphore, same as the remote bridge).
enum WebSearch {
    static func run(_ query: String?) -> (Bool, String) {
        guard let query, !query.trimmingCharacters(in: .whitespaces).isEmpty else {
            return (false, "web_search requires a query.")
        }
        guard let q = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://html.duckduckgo.com/html/?q=\(q)") else {
            return (false, "Could not build the search URL.")
        }

        let sem = DispatchSemaphore(value: 0)
        var result: (Bool, String) = (false, "Search timed out.")
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue("Mozilla/5.0 (iPhone)", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { data, _, error in
            defer { sem.signal() }
            if let error { result = (false, "Search failed: \(error.localizedDescription)"); return }
            guard let data, let html = String(data: data, encoding: .utf8) else {
                result = (false, "No response."); return
            }
            let hits = parse(html)
            result = hits.isEmpty
                ? (true, "No results for \"\(query)\".")
                : (true, "Results for \"\(query)\":\n\n" + hits.prefix(6).joined(separator: "\n\n"))
        }.resume()
        sem.wait()
        return result
    }

    /// DDG HTML results: a `result__a` anchor (title + href) followed by a
    /// `result__snippet` block. Pull title / url / snippet with light regex and
    /// decode the href from DDG's redirect wrapper.
    private static func parse(_ html: String) -> [String] {
        let anchor = try? NSRegularExpression(
            pattern: #"<a[^>]*class="result__a"[^>]*href="([^"]+)"[^>]*>(.*?)</a>"#, options: [.dotMatchesLineSeparators])
        let snippet = try? NSRegularExpression(
            pattern: #"class="result__snippet"[^>]*>(.*?)</a>"#, options: [.dotMatchesLineSeparators])
        let ns = html as NSString
        let full = NSRange(location: 0, length: ns.length)
        let anchors = anchor?.matches(in: html, range: full) ?? []
        let snippets = snippet?.matches(in: html, range: full) ?? []

        var out: [String] = []
        for (i, m) in anchors.enumerated() {
            let rawURL = ns.substring(with: m.range(at: 1))
            let title = clean(ns.substring(with: m.range(at: 2)))
            let snip = i < snippets.count ? clean(ns.substring(with: snippets[i].range(at: 1))) : ""
            out.append("• \(title)\n  \(resolveURL(rawURL))\(snip.isEmpty ? "" : "\n  \(snip)")")
        }
        return out
    }

    /// DDG wraps hrefs as //duckduckgo.com/l/?uddg=<encoded real url>.
    private static func resolveURL(_ raw: String) -> String {
        guard let r = raw.range(of: "uddg=") else {
            return raw.hasPrefix("//") ? "https:" + raw : raw
        }
        let tail = String(raw[r.upperBound...])
        let enc = tail.split(separator: "&").first.map(String.init) ?? tail
        return enc.removingPercentEncoding ?? enc
    }

    private static func clean(_ s: String) -> String {
        var t = s.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        for (e, c) in ["&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#x27;": "'", "&#39;": "'"] {
            t = t.replacingOccurrences(of: e, with: c)
        }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
