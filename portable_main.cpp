#include "PortableWebCrawler.hpp"
#include <iostream>
#include <string>
#include <vector>
#include <cstdlib>

int main(int argc, char *argv[]) {
    // Check if query is provided
    if (argc < 2) {
        std::cout << "\033[1;36m=======================================================================\033[0m\n";
        std::cout << "\033[1;32m                  PORTABLE DEEP RESEARCH ENGINE - C++\033[0m\n";
        std::cout << "\033[1;36m=======================================================================\033[0m\n";
        std::cout << "Usage: ./research-cli-cpp [options] \"your research query\"\n\n";
        std::cout << "Options:\n";
        std::cout << "  --concurrency <N>  Max parallel fetch threads (default: 10)\n";
        std::cout << "  --max-sites <N>    Max unique sites to crawl (default: 15)\n";
        std::cout << "  --timeout <sec>    HTTP request timeout in seconds (default: 12)\n\n";
        std::cout << "Supported Platforms: Windows, Linux, macOS (requires pre-installed 'curl')\n";
        std::cout << "\033[1;36m=======================================================================\033[0m\n";
        return 1;
    }

    int concurrency = 10;
    int maxSites = 15;
    int timeout = 12;
    std::string query;

    for (int i = 1; i < argc; i++) {
        std::string arg = argv[i];
        if (arg == "--concurrency" && i + 1 < argc) {
            concurrency = std::atoi(argv[++i]);
        } else if (arg == "--max-sites" && i + 1 < argc) {
            maxSites = std::atoi(argv[++i]);
        } else if (arg == "--timeout" && i + 1 < argc) {
            timeout = std::atoi(argv[++i]);
        } else if (arg.rfind("-", 0) != 0) {
            // Treat the first non-flag argument as the search query
            if (query.empty()) {
                query = arg;
            }
        }
    }

    if (query.empty()) {
        std::cout << "\033[1;31m[ERROR] No search query provided.\033[0m\n";
        std::cout << "Usage: ./research-cli-cpp [options] \"your research query\"\n";
        return 1;
    }

    // Safety bounds checking
    if (concurrency < 1) concurrency = 1;
    if (concurrency > 100) concurrency = 100;
    if (maxSites < 1) maxSites = 1;
    if (maxSites > 1000) maxSites = 1000;
    if (timeout < 1) timeout = 1;
    if (timeout > 120) timeout = 120;

    std::cout << "\033[1;34m[INFO] Initializing Portable Deep Research Engine...\033[0m\n";
    std::cout << "\033[1;34m[INFO] Query      : \"" << query << "\"\033[0m\n";
    std::cout << "\033[1;34m[INFO] Concurrency: " << concurrency << " threads\033[0m\n";
    std::cout << "\033[1;34m[INFO] Max Sites  : " << maxSites << " sites\033[0m\n";
    std::cout << "\033[1;34m[INFO] Timeout    : " << timeout << " seconds\033[0m\n\n";

    PortableWebCrawler crawler;
    crawler.crawl(query, maxSites, concurrency, timeout, [](const std::string &logLine) {
        if (logLine.rfind("[phase]", 0) == 0) {
            std::cout << "\033[1;33m" << logLine << "\033[0m\n";
        } else if (logLine.rfind("[engine]", 0) == 0) {
            std::cout << "\033[1;32m" << logLine << "\033[0m\n";
        } else if (logLine.rfind("[snapshot]", 0) == 0) {
            std::cout << "\033[1;35m" << logLine << "\033[0m\n";
        } else {
            std::cout << logLine << "\n";
        }
    });

    std::cout << "\033[1;32m[SUCCESS] Portable Research Snapshot synthesis completed.\033[0m\n";
    return 0;
}
