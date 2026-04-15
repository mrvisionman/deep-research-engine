import SwiftUI

struct ContentView: View {
    @StateObject private var engine = ResearchEngine.shared
    @State private var query = ""
    @State private var showSummary = false
    @State private var showActivity = true
    
    var body: some View {
        VStack(spacing: 0) {
            searchHeader
            if engine.isRunning || !engine.results.isEmpty {
                statsBar
            }
            Divider()
            mainContent
            statusBar
        }
        .frame(minWidth: 960, minHeight: 640)
    }
    
    private var searchHeader: some View {
        HStack(spacing: 14) {
            Image(systemName: "network")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(.linearGradient(colors: [.blue, .purple], startPoint: .topLeading, endPoint: .bottomTrailing))
            
            TextField("What do you want to research?", text: $query, onCommit: startSearch)
                .font(.system(size: 20))
                .textFieldStyle(.plain)
                .frame(height: 40)
            
            if engine.isRunning {
                Button(action: { engine.stop() }) {
                    Image(systemName: "stop.circle.fill")
                        .font(.system(size: 24))
                        .foregroundColor(.red)
                }
                .buttonStyle(.plain)
            } else {
                Button(action: startSearch) {
                    Image(systemName: "arrow.right.circle.fill")
                        .font(.system(size: 24))
                        .foregroundColor(query.isEmpty ? .gray : .blue)
                }
                .buttonStyle(.plain)
                .disabled(query.isEmpty)
            }
        }
        .padding(20)
        .background(.bar)
    }
    
    private var statsBar: some View {
        HStack(spacing: 20) {
            StatBadge(icon: "link", value: "\(engine.urlsDiscovered)", label: "URLs", color: .blue)
            StatBadge(icon: "doc.text", value: "\(engine.pagesCrawled)", label: "Pages", color: .green)
            StatBadge(icon: "globe", value: "\(engine.domainsReached)", label: "Domains", color: .orange)
            StatBadge(icon: "magnifyingglass", value: "\(engine.enginesCompleted)/\(engine.totalEngines)", label: "Engines", color: .purple)
            
            Spacer()
            
            if engine.isRunning {
                HStack(spacing: 6) {
                    ProgressView()
                        .scaleEffect(0.6)
                        .controlSize(.small)
                    Text(engine.currentPhase)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            
            Button(action: { showActivity.toggle() }) {
                Image(systemName: showActivity ? "sidebar.right" : "sidebar.right.and.more")
                    .font(.system(size: 14))
            }
            .buttonStyle(.plain)
            .foregroundColor(.secondary)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(Color(nsColor: .controlBackgroundColor))
    }
    
    private var mainContent: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                if showActivity && (engine.isRunning || !engine.activityLog.isEmpty) {
                    activityPanel
                        .frame(width: max(min(geo.size.width * 0.3, 380), 260))
                }
                
                VStack(spacing: 0) {
                    if showSummary && !engine.summary.isEmpty {
                        summaryPanel
                        Divider()
                    }
                    resultsPane
                }
            }
        }
    }
    
    private var activityPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Image(systemName: engine.isRunning ? "pulse" : "list.bullet.rectangle")
                    .foregroundColor(engine.isRunning ? .green : .secondary)
                Text("Live Activity")
                    .font(.headline)
                Spacer()
                if engine.isRunning {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 8, height: 8)
                        .opacity(engine.isRunning ? 1 : 0.3)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color(nsColor: .controlBackgroundColor))
            
            Divider()
            
            ScrollViewReader { proxy in
                List {
                    ForEach(engine.activityLog) { entry in
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: entry.icon)
                                .foregroundColor(entry.color)
                                .font(.system(size: 10))
                                .frame(width: 14)
                            
                            Text(entry.text)
                                .font(.system(size: 10, design: .monospaced))
                                .lineLimit(3)
                                .fixedSize(horizontal: false, vertical: true)
                            
                            Spacer(minLength: 0)
                            
                            Text(entry.timestamp, style: .time)
                                .font(.system(size: 8, design: .monospaced))
                                .foregroundColor(.secondary)
                        }
                        .padding(.vertical, 1)
                        .id(entry.id)
                    }
                }
                .listStyle(.plain)
                .onChange(of: engine.activityLog.count) {
                    if let last = engine.activityLog.last {
                        withAnimation {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }
    
    private var summaryPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "doc.text.magnifyingglass")
                    .foregroundColor(.purple)
                Text("Research Snapshot")
                    .font(.headline)
                Spacer()
                Button { showSummary = false } label: {
                    Image(systemName: "xmark.circle")
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
            }
            ScrollView {
                Text(engine.summary)
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
            }
            .frame(maxHeight: 220)
        }
        .padding(16)
        .background(Color(nsColor: .textBackgroundColor))
    }
    
    private var resultsPane: some View {
        Group {
            if engine.results.isEmpty && !engine.isRunning {
                emptyState
            } else {
                ScrollViewReader { proxy in
                    List {
                        ForEach(engine.results) { result in
                            ResultRow(result: result)
                                .id(result.id)
                        }
                    }
                    .listStyle(.inset)
                    .onChange(of: engine.results.count) {
                        if let last = engine.results.last {
                            withAnimation {
                                proxy.scrollTo(last.id, anchor: .bottom)
                            }
                        }
                    }
                }
            }
        }
    }
    
    private var emptyState: some View {
        VStack(spacing: 20) {
            Image(systemName: "globe")
                .font(.system(size: 56, weight: .thin))
                .foregroundStyle(.linearGradient(colors: [.blue, .purple], startPoint: .topLeading, endPoint: .bottomTrailing))
            Text("Deep Research Engine")
                .font(.system(size: 28, weight: .bold))
            Text("Searches 10 engines, crawls thousands of pages,\nassembles a research snapshot")
                .font(.body)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    
    private var statusBar: some View {
        HStack {
            if engine.isRunning {
                Text(engine.statusMessage)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            } else if !engine.results.isEmpty {
                Text("\(engine.results.count) results from \(engine.domainsReached) domains")
                    .font(.caption)
                    .foregroundColor(.secondary)
                
                Spacer()
                
                Button("View Snapshot") { showSummary.toggle() }
                    .font(.caption)
                    .buttonStyle(.bordered)
            }
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(.bar)
    }
    
    private func startSearch() {
        guard !query.isEmpty else { return }
        showSummary = false
        showActivity = true
        engine.search(query: query) {}
    }
}

struct StatBadge: View {
    let icon: String
    let value: String
    let label: String
    let color: Color
    
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 11))
                .foregroundColor(color)
            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(.system(size: 14, weight: .bold, design: .monospaced))
                Text(label)
                    .font(.system(size: 8))
                    .foregroundColor(.secondary)
            }
        }
    }
}

struct ResultRow: View {
    let result: SearchResult
    
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                if let rel = result.relevance {
                    Circle()
                        .fill(rel > 0.6 ? Color.green : rel > 0.3 ? Color.orange : Color.gray)
                        .frame(width: 8, height: 8)
                }
                
                Link(destination: URL(string: result.url)!) {
                    Text(result.title)
                        .font(.headline)
                        .lineLimit(1)
                }
                
                Spacer()
                
                Text(result.sourceName)
                    .font(.caption2)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.accentColor.opacity(0.12))
                    .cornerRadius(3)
            }
            
            Text(result.snippet)
                .font(.body)
                .foregroundColor(.secondary)
                .lineLimit(3)
                .textSelection(.enabled)
            
            Text(result.url)
                .font(.system(size: 10))
                .foregroundColor(.blue.opacity(0.7))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.vertical, 4)
    }
}

#Preview {
    ContentView()
}