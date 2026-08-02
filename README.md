# Deep Research Engine (Borderline SOTA)

Native macOS application, SwiftUI GUI, C++ Objective-C++ crawler engine, and a **Pure, Standalone C++ Variant** designed to run headless with high speed and browser emulation on Windows, Linux, and macOS laptops.

Searches across 10 search engines, crawls discovered pages in parallel, extracts metadata and cleans boilerplate, scores relevance with BM25 proximity, and synthesizes a high-fidelity research snapshot.

---

## SOTA Architectural Upgrades

This engine incorporates borderline state-of-the-art information retrieval, cybersecurity, and synthesis pipelines:

1. **Anti-Scraping & Block Bypass**: Integrates dynamic User-Agent rotation (rotating Chrome, Safari, Firefox, Edge, and iOS/Android UAs) and standard headers (`Accept`, `Accept-Language`, `DNT`, `Connection: keep-alive`) to emulate real web browsers.
2. **O(N) Tag Stripper & Boilerplate Filter (ReDoS Protection)**: Replaced standard backtracking regexes with a linear-time single-pass C++ layout state-machine that skips content in script/style/nav/aside/footer/form blocks and filters remaining paragraphs via text-to-anchor link density heuristics.
3. **Advanced BM25 & Proximity Scoring**: Upgrades keyword matching to log-frequency term weighting (TF), unique-query-term coverage multipliers, minimum-term-distance proximity boosts, and trusted domain authority multipliers (boosting `.edu`, `.gov`, `.mil`, and reference journals while penalizing stubs).
4. **Automated Fact & Claims Synthesis**: Automatically splits text into sentences and mines for statistical indicators (numbers, dates, currency, percentages) and claims (verbs like *concluded, discovered, announced, breakthrough*), de-duplicating and citing them.
5. **Q&A FAQ Mining**: Detects direct user-oriented questions ending in `?` and pairs them with their subsequent answer sentences to provide instant context mappings.
6. **Thread-Safety, Concurrency Limit & MIME-Type Guards**: Synchronizes concurrent state writes with `@synchronized` blocks, uses safe UTF-8 conversions, ignores binary/media MIME types, caps payload lengths to 5MB, and implements an **Atomic Concurrency Controller** to prevent thread exhaustion.

---

## 1. Native macOS Target (SwiftUI + Objective-C++)

### Architecture
- **SwiftUI GUI** — search bar, live activity log, stats counters, result list, snapshot viewer
- **Objective-C++/C++ crawler engine** — multi-engine search, deep crawling, HTML parsing, relevance scoring
- **CLI tool** — headless research from the terminal, same engine

### Search Engines
DuckDuckGo, Brave, Ecosia, Qwant, Mojeek, Startpage, Swisscows, Yandex, Bing, Google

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

### Usage & Advanced Customization Flags
```bash
# Run deep research from the console with default values
./research-cli-cpp "your search query"

# Run with customized concurrency threads, crawled sites limit, and HTTP timeout
./research-cli-cpp --concurrency 20 --max-sites 30 --timeout 8 "machine learning in medicine"
```

#### Options:
- `--concurrency <N>` : Maximum parallel fetch threads executing at once (default: `10`, range: `1` to `100`).
- `--max-sites <N>`   : Maximum unique sites to discover and crawl (default: `15`, range: `1` to `1000`).
- `--timeout <sec>`   : HTTP request timeout in seconds per page load (default: `12`, range: `1` to `120`).
