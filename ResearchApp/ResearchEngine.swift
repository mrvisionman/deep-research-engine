import SwiftUI

struct ActivityEntry: Identifiable {
    let id = UUID()
    let text: String
    let icon: String
    let color: Color
    let timestamp: Date
}

struct SearchResult: Identifiable {
    let id = UUID()
    var url: String
    var title: String
    var snippet: String
    var sourceName: String
    var timestamp: Date
    var relevance: Double?
}

@MainActor
class ResearchEngine: NSObject, ObservableObject, CrawlerDelegate {
    static let shared = ResearchEngine()
    
    @Published var results: [SearchResult] = []
    @Published var statusMessage: String = ""
    @Published var summary: String = ""
    @Published var isRunning: Bool = false
    @Published var activityLog: [ActivityEntry] = []
    @Published var urlsDiscovered: Int = 0
    @Published var pagesCrawled: Int = 0
    @Published var domainsReached: Int = 0
    @Published var enginesCompleted: Int = 0
    @Published var totalEngines: Int = 10
    @Published var currentPhase: String = ""
    
    private var crawler: WebCrawler?
    private var seenDomains: Set<String> = []
    
    override init() {
        super.init()
        self.crawler = WebCrawler()
        self.crawler?.delegate = self
    }
    
    func search(query: String, completion: @escaping () -> Void) {
        results.removeAll()
        summary = ""
        activityLog.removeAll()
        urlsDiscovered = 0
        pagesCrawled = 0
        domainsReached = 0
        enginesCompleted = 0
        seenDomains.removeAll()
        currentPhase = ""
        isRunning = true
        
        addLog("Researching: \"\(query)\"", icon: "magnifyingglass", color: .blue)
        
        crawler?.crawl(withQuery: query, maxSites: 500) { [weak self] in
            Task { @MainActor in
                self?.isRunning = false
                self?.currentPhase = "Complete"
                if let self {
                    self.addLog("Done — \(self.results.count) results from \(self.domainsReached) domains", icon: "checkmark.circle.fill", color: .green)
                }
                completion()
            }
        }
    }
    
    func stop() {
        crawler?.stop()
        addLog("Stopped", icon: "stop.circle", color: .red)
    }
    
    private func addLog(_ text: String, icon: String, color: Color) {
        activityLog.append(ActivityEntry(text: text, icon: icon, color: color, timestamp: Date()))
        if activityLog.count > 500 {
            activityLog.removeFirst(activityLog.count - 500)
        }
    }
    
    // MARK: - CrawlerDelegate
    
    nonisolated func crawler(_ crawler: WebCrawler, didFindResultWithTitle title: String, url: String, snippet: String, sourceName: String, relevance: Double) {
        Task { @MainActor in
            let result = SearchResult(url: url, title: title, snippet: snippet, sourceName: sourceName, timestamp: Date(), relevance: relevance)
            self.results.append(result)
            self.pagesCrawled += 1
            
            if let host = URL(string: url)?.host, !self.seenDomains.contains(host) {
                self.seenDomains.insert(host)
                self.domainsReached = self.seenDomains.count
            }
        }
    }
    
    nonisolated func crawler(_ crawler: WebCrawler, didUpdateStatus message: String) {
        Task { @MainActor in
            self.statusMessage = message
        }
    }
    
    nonisolated func crawler(_ crawler: WebCrawler, didStartEngine engineName: String) {
        Task { @MainActor in
            self.currentPhase = "Phase 1: Search Engines"
            self.addLog("Querying \(engineName)...", icon: "globe", color: .orange)
        }
    }
    
    nonisolated func crawler(_ crawler: WebCrawler, didFinishEngine engineName: String, resultsCount count: Int) {
        Task { @MainActor in
            self.enginesCompleted += 1
            self.urlsDiscovered += count
            self.addLog("\(engineName): \(count) URLs", icon: "checkmark.circle", color: .green)
        }
    }
    
    nonisolated func crawler(_ crawler: WebCrawler, didFinishPhase phaseName: String) {
        Task { @MainActor in
            self.currentPhase = phaseName
            self.addLog("→ \(phaseName)", icon: "arrow.right.circle", color: .blue)
        }
    }
    
    nonisolated func crawler(_ crawler: WebCrawler, didStartCrawl url: String) {
        Task { @MainActor in
            if let host = URL(string: url)?.host {
                self.addLog("Fetching \(host)...", icon: "arrow.down.circle", color: .gray)
            }
        }
    }
    
    nonisolated func crawler(_ crawler: WebCrawler, didCompleteSummary summaryText: String) {
        Task { @MainActor in
            self.summary = summaryText
            self.addLog("Snapshot assembled", icon: "doc.text.fill", color: .purple)
        }
    }
}