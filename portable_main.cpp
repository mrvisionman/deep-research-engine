#include "PortableWebCrawler.hpp"
#include <iostream>
#include <string>
#include <vector>

int main(int argc, char *argv[]) {
    if (argc < 2) {
        std::cout << "\033[1;36m=======================================================================\033[0m\n";
        std::cout << "\033[1;32m                  PORTABLE DEEP RESEARCH ENGINE - C++\033[0m\n";
        std::cout << "\033[1;36m=======================================================================\033[0m\n";
        std::cout << "Usage: ./research-cli-cpp \"your research query\"\n\n";
        std::cout << "Supported Platforms: Windows, Linux, macOS (requires pre-installed 'curl')\n";
        std::cout << "\033[1;36m=======================================================================\033[0m\n";
        return 1;
    }

    std::string query = argv[1];
    std::cout << "\033[1;34m[INFO] Initializing Portable Deep Research Engine...\033[0m\n";
    std::cout << "\033[1;34m[INFO] Query: \"" << query << "\"\033[0m\n\n";

    PortableWebCrawler crawler;
    crawler.crawl(query, 15, [](const std::string &logLine) {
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
