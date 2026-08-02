# Deep Research Engine (Borderline SOTA)

Native macOS application, SwiftUI GUI, C++ Objective-C++ crawler engine, and a **Pure, Standalone C++ Variant** designed to run headless on Windows, Linux, and macOS laptops.

Searches across 10 search engines, crawls discovered pages in parallel, extracts metadata and cleans boilerplate, scores relevance with BM25 proximity, and synthesizes a high-fidelity research snapshot.

---

## SOTA Architectural Upgrades

This engine incorporates borderline state-of-the-art information retrieval, cybersecurity, and synthesis pipelines:

1. **O(N) Tag Stripper & Boilerplate Filter (ReDoS Protection)**: Replaced standard backtracking regexes with a linear-time single-pass C++ layout state-machine that skips content in script/style/nav/aside/footer/form blocks and filters remaining paragraphs via text-to-anchor link density heuristics.
2. **Advanced BM25 & Proximity Scoring**: Upgrades keyword matching to log-frequency term weighting (TF), unique-query-term coverage multipliers, minimum-term-distance proximity boosts, and trusted domain authority multipliers (boosting `.edu`, `.gov`, `.mil`, and reference journals while penalizing stubs).
3. **Automated Fact & Claims Synthesis**: Automatically splits text into sentences and mines for statistical indicators (numbers, dates, currency, percentages) and claims (verbs like *concluded, discovered, announced, breakthrough*), de-duplicating and citing them.
4. **Q&A FAQ Mining**: Detects direct user-oriented questions ending in `?` and pairs them with their subsequent answer sentences to provide instant context mappings.
5. **Thread-Safety & MIME-Type Guards**: Synchronizes concurrent state writes with `@synchronized` blocks, uses safe UTF-8 conversions, ignores binary/media MIME types, and caps payload lengths to 5MB to prevent memory exhaustion.

---

## 1. Native macOS Target (SwiftUI + Objective-C++)

### Architecture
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

### Requirements
- macOS 14.0+
- Xcode 15+
- [xcodegen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)

### Build
```bash
# Generate Xcode project
xcodegen generate

# Build GUI app
xcodebuild -project ResearchApp.xcodeproj -scheme ResearchApp -configuration Release build

# Build CLI tool
xcodebuild -project ResearchApp.xcodeproj -scheme research-cli -configuration Release build
```

---

## 2. Portable Standalone C++ Variant (Windows / Linux / macOS)

A pure C++17 variant with zero external dependencies to link, fully compatible with Windows (via MSVC/GCC), Linux (GCC/Clang), and macOS. It uses a lightweight `std::async` thread-pool for parallel crawls and child-process `curl` pipelines to handle SSL/HTTPS connections safely out-of-the-box.

### Requirements
- C++17 compliant compiler (GCC 9+, Clang 10+, MSVC 2019+)
- Pre-installed `curl` available in the `PATH` (pre-installed on Windows 10/11, macOS, and Linux)

### Build
```bash
# Compile on Linux / macOS
g++ -std=c++17 -O3 portable_main.cpp -o research-cli-cpp

# Compile on Windows (MinGW/MSVC)
cl /EHsc /O2 /std:c++17 portable_main.cpp /Fe:research-cli-cpp.exe
```

### Usage
```bash
# Run deep research from the console
./research-cli-cpp "your search query"
```

---

## Features Summary

- 10 parallel search engines
- Linear O(N) C++ HTML parser & boilerplate density filter
- URL filtering & Redirect unwrapper (Google, Startpage, etc.)
- BM25 and Term Proximity relevance scoring per query term
- Multi-threaded parallel fetching using std::async (Portable) or NSURLSession (Mac)
- Automated findings mining, Q&A extraction, and domain-tiered bibliography synthesis
