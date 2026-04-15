# Deep Research Engine

Native macOS application and CLI tool that searches across 10 search engines, crawls thousands of websites, extracts and parses content, and assembles a research snapshot.

## Architecture

- **SwiftUI GUI** — search bar, live activity log, stats counters, result list, snapshot viewer
- **Objective-C++/C++ crawler engine** — multi-engine search, deep crawling, HTML parsing, relevance scoring
- **CLI tool** — headless research from the terminal, same engine

### Search Engines
DuckDuckGo, Brave, Ecosia, Qwant, Mojeek, Startpage, Swisscows, Yandex, Bing, Google

### Crawl Pipeline
1. **Phase 1** — Query all 10 search engines in parallel, extract result URLs
2. **Phase 1b** — Crawl discovered pages, extract text, score relevance
3. **Phase 2** — Deep crawl: follow links from discovered pages
4. **Phase 3** — Assemble research snapshot with domain/URL counts

## Requirements

- macOS 14.0+
- Xcode 15+
- [xcodegen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)

## Build

```bash
# Generate Xcode project
xcodegen generate

# Build GUI app
xcodebuild -project ResearchApp.xcodeproj -scheme ResearchApp -configuration Release build

# Build CLI tool
xcodebuild -project ResearchApp.xcodeproj -scheme research-cli -configuration Release build
```

## Usage — GUI

Open the app, type a search query, press Enter. Watch the live activity log on the left panel as it queries engines and crawls pages. Results stream in with relevance scores. Click "View Snapshot" for the full summary.

## Usage — CLI

```bash
# Full output with per-result logging
research-cli "your search query"

# Summary only
research-cli --summary-only "your search query"
```

## Features

- 10 parallel search engines
- C++ HTML parser (no external dependencies)
- URL filtering (blacklists ad/tracker/login pages, media files)
- Relevance scoring per query term
- Live activity log with timestamps
- Domain/URL/page counters
- Deep crawl (follows links from initial results)
- Research snapshot assembly