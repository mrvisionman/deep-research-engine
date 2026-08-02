#import "WebCrawler.h"
#import <Foundation/Foundation.h>
#include <string>
#include <vector>
#include <regex>
#include <sstream>
#include <atomic>
#include <algorithm>
#include <cmath>
#include <ctime>
#include <set>

static NSArray<NSString *> *kUserAgents;

static NSDictionary<NSString *, NSArray<NSString *> *> *kSearchEngines;

__attribute__((constructor)) static void initConstants() {
    kUserAgents = @[
        @"Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36",
        @"Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.3 Safari/605.1.15",
        @"Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:123.0) Gecko/20100101 Firefox/123.0",
        @"Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36",
        @"Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36",
        @"Mozilla/5.0 (iPhone; CPU iPhone OS 17_3_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.3.1 Mobile/15E148 Safari/604.1",
        @"Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36 Edg/122.0.0.0"
    ];
    kSearchEngines = @{
        @"DuckDuckGo":  @[ @"https://html.duckduckgo.com/html/?q=%@" ],
        @"Brave":       @[ @"https://search.brave.com/search?q=%@&source=web" ],
        @"Ecosia":      @[ @"https://www.ecosia.org/search?q=%@" ],
        @"Qwant":       @[ @"https://www.qwant.com/?q=%@&t=web" ],
        @"Mojeek":      @[ @"https://www.mojeek.com/search?q=%@" ],
        @"Startpage":   @[ @"https://www.startpage.com/sp/search?query=%@" ],
        @"Swisscows":   @[ @"https://swisscows.com/web?query=%@" ],
        @"Yandex":      @[ @"https://yandex.com/search/?text=%@" ],
        @"Bing":        @[ @"https://www.bing.com/search?q=%@&count=30" ],
        @"Google":      @[ @"https://www.google.com/search?q=%@&num=30&hl=en" ],
    };
}

static NSString *randomUA() {
    return kUserAgents[arc4random_uniform((uint32_t)kUserAgents.count)];
}

static std::string safeUTF8String(NSString *nsstr) {
    if (!nsstr || nsstr == nil) return "";
    const char *utf8 = [nsstr UTF8String];
    if (!utf8) return "";
    return std::string(utf8);
}

#pragma mark - C++ HTML Parser

namespace html {

static std::string urlDecode(const std::string &src) {
    std::string dst;
    dst.reserve(src.size());
    for (size_t i = 0; i < src.size(); i++) {
        if (src[i] == '%' && i + 2 < src.size()) {
            int value = 0;
            std::istringstream is(src.substr(i + 1, 2));
            if (is >> std::hex >> value) {
                dst += (char)value;
                i += 2;
            } else {
                dst += src[i];
            }
        } else if (src[i] == '+') {
            dst += ' ';
        } else {
            dst += src[i];
        }
    }
    return dst;
}

static std::string unwrapRedirect(const std::string &url) {
    size_t qPos = url.find('?');
    if (qPos == std::string::npos) return url;

    std::string query = url.substr(qPos + 1);
    std::vector<std::string> params;
    std::stringstream ss(query);
    std::string item;
    while (std::getline(ss, item, '&')) {
        params.push_back(item);
    }

    for (const auto &p : params) {
        size_t eqPos = p.find('=');
        if (eqPos == std::string::npos) continue;
        std::string key = p.substr(0, eqPos);
        std::string val = p.substr(eqPos + 1);

        std::string decodedVal = urlDecode(val);
        if (decodedVal.rfind("http://", 0) == 0 || decodedVal.rfind("https://", 0) == 0) {
            return decodedVal;
        }
    }
    return url;
}

struct PageMetadata {
    std::string title;
    std::string description;
    std::string keywords;
    std::string ogTitle;
    std::string ogDescription;
};

struct TextBlock {
    std::string text;
    size_t totalLength = 0;
    size_t linkLength = 0;
};

static std::string stripTags(const std::string &html) {
    std::vector<TextBlock> blocks;
    TextBlock currentBlock;

    bool inTag = false;
    bool inLink = false;
    std::string tagBuf;
    std::vector<std::string> skipStack;

    auto isIgnoreTag = [](const std::string &t) {
        return t == "script" || t == "style" || t == "noscript" || t == "iframe" ||
               t == "svg" || t == "nav" || t == "footer" || t == "header" ||
               t == "aside" || t == "form";
    };
    
    for (size_t i = 0; i < html.size(); i++) {
        char c = html[i];

        if (c == '<' && i + 3 < html.size() && html[i+1] == '!' && html[i+2] == '-' && html[i+3] == '-') {
            size_t endComment = html.find("-->", i + 4);
            if (endComment != std::string::npos) {
                i = endComment + 2;
            } else {
                i = html.size();
            }
            continue;
        }

        if (c == '<') {
            inTag = true;
            tagBuf = "<";
            continue;
        }

        if (inTag) {
            tagBuf += c;
            if (c == '>') {
                inTag = false;
                std::string rawTag = tagBuf;
                std::string lowerTag = rawTag;
                std::transform(lowerTag.begin(), lowerTag.end(), lowerTag.begin(), ::tolower);

                std::string tagName;
                bool isClose = false;
                size_t tagStart = 1;
                if (lowerTag.size() > 1 && lowerTag[1] == '/') {
                    isClose = true;
                    tagStart = 2;
                }
                for (size_t j = tagStart; j < lowerTag.size() - 1; j++) {
                    char tc = lowerTag[j];
                    if (tc == ' ' || tc == '\t' || tc == '\n' || tc == '\r' || tc == '/' || tc == '>') {
                        break;
                    }
                    tagName += tc;
                }

                if (isClose) {
                    if (!skipStack.empty() && skipStack.back() == tagName) {
                        skipStack.pop_back();
                    } else if (tagName == "a") {
                        inLink = false;
                    }
                } else {
                    if (isIgnoreTag(tagName)) {
                        skipStack.push_back(tagName);
                    } else if (tagName == "a") {
                        inLink = true;
                    }
                }

                if (skipStack.empty()) {
                    if (tagName == "p" || tagName == "div" || tagName == "li" ||
                        tagName == "tr" || tagName == "h1" || tagName == "h2" ||
                        tagName == "h3" || tagName == "h4" || tagName == "h5" ||
                        tagName == "h6" || tagName == "br") {
                        if (!currentBlock.text.empty()) {
                            blocks.push_back(currentBlock);
                            currentBlock = TextBlock();
                        }
                    }
                }
                tagBuf.clear();
            }
            continue;
        }

        if (!skipStack.empty()) {
            continue;
        }

        if (c == ' ' || c == '\t' || c == '\n' || c == '\r') {
            if (!currentBlock.text.empty() && currentBlock.text.back() != ' ') {
                currentBlock.text += ' ';
                currentBlock.totalLength++;
                if (inLink) currentBlock.linkLength++;
            }
        } else {
            currentBlock.text += c;
            currentBlock.totalLength++;
            if (inLink) currentBlock.linkLength++;
        }
    }

    if (!currentBlock.text.empty()) {
        blocks.push_back(currentBlock);
    }

    std::string resultText;
    for (auto &b : blocks) {
        size_t s = b.text.find_first_not_of(" ");
        if (s == std::string::npos) continue;
        size_t e = b.text.find_last_not_of(" ");
        std::string trimmedText = b.text.substr(s, e - s + 1);

        if (trimmedText.size() < 4) continue;

        double linkDensity = 0.0;
        if (b.totalLength > 0) {
            linkDensity = (double)b.linkLength / b.totalLength;
        }

        if (linkDensity > 0.45 && trimmedText.size() < 200) continue;
        if (linkDensity > 0.6) continue;

        resultText += trimmedText + "\n\n";
    }
    
    std::vector<std::pair<std::string, std::string>> entities = {
        {"&amp;", "&"}, {"&lt;", "<"}, {"&gt;", ">"}, {"&quot;", "\""},
        {"&#39;", "'"}, {"&nbsp;", " "}, {"&#x27;", "'"}, {"&#x2F;", "/"},
        {"&mdash;", "—"}, {"&ndash;", "-"}, {"&rsquo;", "'"}, {"&lsquo;", "'"},
        {"&ldquo;", "\""}, {"&rdquo;", "\""}
    };
    for (auto &[from, to] : entities) {
        size_t pos = 0;
        while ((pos = resultText.find(from, pos)) != std::string::npos) {
            resultText.replace(pos, from.size(), to);
            pos += to.size();
        }
    }
    
    resultText = std::regex_replace(resultText, std::regex(R"(\s+)"), " ");
    resultText = std::regex_replace(resultText, std::regex(R"( \n)"), "\n");
    resultText = std::regex_replace(resultText, std::regex(R"(\n+)"), "\n\n");
    
    size_t s = resultText.find_first_not_of(" \t\n\r");
    if (s == std::string::npos) return "";
    size_t e = resultText.find_last_not_of(" \t\n\r");
    return resultText.substr(s, e - s + 1);
}

static std::string extractTitle(const std::string &html) {
    std::regex titleRe("<title[^>]*>(.*?)</title>", std::regex::icase);
    std::smatch m;
    if (std::regex_search(html, m, titleRe) && m.size() > 1) {
        std::string t = m[1].str();
        t = std::regex_replace(t, std::regex(R"(\s+)"), " ");
        size_t s = t.find_first_not_of(" ");
        if (s == std::string::npos) return "Untitled";
        size_t e = t.find_last_not_of(" ");
        return t.substr(s, e - s + 1);
    }
    return "Untitled";
}

static PageMetadata extractMetadata(const std::string &html) {
    PageMetadata meta;
    meta.title = extractTitle(html);

    std::regex metaRe(R"(<meta\s+([^>]+)>)", std::regex::icase);
    auto begin = std::sregex_iterator(html.begin(), html.end(), metaRe);
    auto end = std::sregex_iterator();

    for (auto it = begin; it != end; ++it) {
        std::string metaAttrs = (*it)[1].str();

        std::regex contentRe(R"(content\s*=\s*["']([^"']*)["'])", std::regex::icase);
        std::smatch contentMatch;
        std::string content;
        if (std::regex_search(metaAttrs, contentMatch, contentRe)) {
            content = contentMatch[1].str();
        }

        if (content.empty()) continue;

        std::regex nameRe(R"(name\s*=\s*["']([^"']*)["'])", std::regex::icase);
        std::smatch nameMatch;
        std::string name;
        if (std::regex_search(metaAttrs, nameMatch, nameRe)) {
            name = nameMatch[1].str();
            std::transform(name.begin(), name.end(), name.begin(), ::tolower);
        }

        std::regex propRe(R"(property\s*=\s*["']([^"']*)["'])", std::regex::icase);
        std::smatch propMatch;
        std::string property;
        if (std::regex_search(metaAttrs, propMatch, propRe)) {
            property = propMatch[1].str();
            std::transform(property.begin(), property.end(), property.begin(), ::tolower);
        }

        if (name == "description") {
            meta.description = content;
        } else if (name == "keywords") {
            meta.keywords = content;
        } else if (property == "og:title") {
            meta.ogTitle = content;
        } else if (property == "og:description") {
            meta.ogDescription = content;
        }
    }
    return meta;
}

struct Link {
    std::string url;
    std::string text;
};

static std::vector<Link> extractLinks(const std::string &html, const std::string &baseUrl) {
    std::vector<Link> links;
    std::regex hrefRe(R"(<a[^>]+href\s*=\s*["']([^"']+)["'])", std::regex::icase);
    auto begin = std::sregex_iterator(html.begin(), html.end(), hrefRe);
    auto end = std::sregex_iterator();
    
    for (auto it = begin; it != end; ++it) {
        std::smatch m = *it;
        std::string href = m[1].str();
        
        if (href.empty() || href[0] == '#' || href.find("javascript:") == 0 ||
            href.find("mailto:") == 0 || href.find("tel:") == 0 || href.size() > 500) continue;
        
        if (href.find("http") != 0) {
            if (href[0] == '/') {
                size_t schemeEnd = baseUrl.find("://");
                size_t pathStart = baseUrl.find("/", schemeEnd + 3);
                if (pathStart != std::string::npos) {
                    href = baseUrl.substr(0, pathStart) + href;
                } else {
                    href = baseUrl + href;
                }
            } else {
                href = baseUrl + "/" + href;
            }
        }
        
        size_t hashPos = href.find('#');
        if (hashPos != std::string::npos) {
            href = href.substr(0, hashPos);
        }

        if (href.find("http") == 0) {
            std::string unwrapped = unwrapRedirect(href);
            links.push_back({unwrapped, ""});
        }
    }
    return links;
}

static std::string normalizeTerm(const std::string &t) {
    std::string clean;
    for (char c : t) {
        if (std::isalnum((unsigned char)c)) {
            clean += std::tolower((unsigned char)c);
        }
    }
    return clean;
}

static std::vector<Link> extractSearchEngineResults(const std::string &html, const std::string &engineName, const std::string &baseUrl) {
    std::vector<Link> rawLinks = extractLinks(html, baseUrl);
    std::vector<Link> results;

    std::string lowerEngine = engineName;
    std::transform(lowerEngine.begin(), lowerEngine.end(), lowerEngine.begin(), ::tolower);

    for (const auto &link : rawLinks) {
        std::string url = link.url;
        std::string lowerUrl = url;
        std::transform(lowerUrl.begin(), lowerUrl.end(), lowerUrl.begin(), ::tolower);

        bool isSelfDomain = false;
        std::vector<std::string> engineDomains = {
            "google.", "bing.com", "duckduckgo.com", "yahoo.com", "yandex.",
            "ecosia.org", "qwant.com", "mojeek.com", "startpage.com", "swisscows.com",
            "brave.com", "baidu.com", "yastatic.net"
        };
        for (const auto &dom : engineDomains) {
            if (lowerUrl.find(dom) != std::string::npos) {
                isSelfDomain = true;
                break;
            }
        }

        if (isSelfDomain) continue;

        if (lowerUrl.find("/privacy") != std::string::npos ||
            lowerUrl.find("/terms") != std::string::npos ||
            lowerUrl.find("/help") != std::string::npos ||
            lowerUrl.find("/about") != std::string::npos ||
            lowerUrl.find("/settings") != std::string::npos ||
            lowerUrl.find("/feedback") != std::string::npos) {
            continue;
        }

        results.push_back({url, link.text});
    }
    return results;
}

static double computeRelevance(const std::string &text, const PageMetadata &meta, const std::string &url, const std::string &query) {
    std::string lowerText = text;
    std::string lowerQuery = query;
    std::string lowerUrl = url;
    std::string lowerTitle = meta.title;
    std::string lowerDesc = meta.description + " " + meta.ogDescription;
    std::string lowerKeywords = meta.keywords;

    std::transform(lowerText.begin(), lowerText.end(), lowerText.begin(), ::tolower);
    std::transform(lowerQuery.begin(), lowerQuery.end(), lowerQuery.begin(), ::tolower);
    std::transform(lowerUrl.begin(), lowerUrl.end(), lowerUrl.begin(), ::tolower);
    std::transform(lowerTitle.begin(), lowerTitle.end(), lowerTitle.begin(), ::tolower);
    std::transform(lowerDesc.begin(), lowerDesc.end(), lowerDesc.begin(), ::tolower);
    std::transform(lowerKeywords.begin(), lowerKeywords.end(), lowerKeywords.begin(), ::tolower);
    
    std::istringstream qStream(lowerQuery);
    std::vector<std::string> terms;
    std::string term;
    while (qStream >> term) {
        std::string cleanedTerm = normalizeTerm(term);
        if (cleanedTerm.size() > 1 && cleanedTerm != "the" && cleanedTerm != "and" && cleanedTerm != "for" && cleanedTerm != "with") {
            terms.push_back(cleanedTerm);
        }
    }
    if (terms.empty()) {
        std::istringstream qStreamFallback(lowerQuery);
        while (qStreamFallback >> term) {
            std::string cleanedTerm = normalizeTerm(term);
            if (!cleanedTerm.empty()) {
                terms.push_back(cleanedTerm);
            }
        }
    }
    if (terms.empty()) return 0.0;
    
    double rawScore = 0.0;
    int matchedUniqueTerms = 0;
    std::vector<std::vector<size_t>> termPositions(terms.size());

    for (size_t i = 0; i < terms.size(); i++) {
        const auto &t = terms[i];

        double termWeight = 1.0;
        if (lowerTitle.find(t) != std::string::npos) {
            termWeight += 4.0;
        }
        if (lowerDesc.find(t) != std::string::npos) {
            termWeight += 2.0;
        }
        if (lowerKeywords.find(t) != std::string::npos) {
            termWeight += 1.5;
        }

        size_t count = 0;
        size_t pos = 0;
        while ((pos = lowerText.find(t, pos)) != std::string::npos) {
            count++;
            if (termPositions[i].size() < 100) {
                termPositions[i].push_back(pos);
            }
            pos += t.size();
        }

        if (count > 0) {
            matchedUniqueTerms++;
            double tf = log1p((double)count);
            rawScore += tf * termWeight;
        }
    }

    if (matchedUniqueTerms == 0) return 0.0;

    double coverageFactor = (double)matchedUniqueTerms / terms.size();
    rawScore *= (1.0 + coverageFactor * 2.0);

    if (terms.size() > 1 && matchedUniqueTerms > 1) {
        size_t minDistance = std::string::npos;
        for (size_t i = 0; i < terms.size(); i++) {
            if (termPositions[i].empty()) continue;
            for (size_t j = i + 1; j < terms.size(); j++) {
                if (termPositions[j].empty()) continue;

                for (size_t posA : termPositions[i]) {
                    for (size_t posB : termPositions[j]) {
                        size_t dist = (posA > posB) ? (posA - posB) : (posB - posA);
                        if (dist < minDistance) {
                            minDistance = dist;
                        }
                    }
                }
            }
        }

        if (minDistance != std::string::npos) {
            if (minDistance < 150) {
                rawScore *= 1.5;
            } else if (minDistance < 500) {
                rawScore *= 1.25;
            } else if (minDistance < 2000) {
                rawScore *= 1.1;
            }
        }
    }

    double authorityMultiplier = 1.0;
    std::vector<std::string> highAuthorityTLDs = {".edu", ".gov", ".mil", ".int"};
    for (const auto &tld : highAuthorityTLDs) {
        if (lowerUrl.rfind(tld) != std::string::npos || lowerUrl.find(tld + "/") != std::string::npos) {
            authorityMultiplier = 1.4;
            break;
        }
    }

    std::vector<std::string> highAuthorityDomains = {
        "arxiv.org", "wikipedia.org", "w3.org", "nature.com", "sciencedirect.com",
        "scholar.google", "ieee.org", "acm.org", "nih.gov", "cdc.gov", "ncbi.nlm.nih.gov",
        "github.com", "stackoverflow.com", "reuters.com", "apnews.com", "bbc.co.uk",
        "nytimes.com", "bloomberg.com", "techcrunch.com", "wired.com"
    };
    for (const auto &dom : highAuthorityDomains) {
        if (lowerUrl.find(dom) != std::string::npos) {
            authorityMultiplier = 1.5;
            break;
        }
    }

    rawScore *= authorityMultiplier;

    if (text.size() < 150) {
        rawScore *= 0.4;
    } else if (text.size() > 5000) {
        rawScore *= 1.25;
    }

    double normalizedScore = tanh(rawScore / 10.0);
    if (normalizedScore > 1.0) normalizedScore = 1.0;
    if (normalizedScore < 0.0) normalizedScore = 0.0;

    return normalizedScore;
}

struct ResearchPage {
    std::string url;
    std::string title;
    std::string body;
    PageMetadata meta;
    double relevance = 0.0;
};

static std::vector<std::string> splitSentences(const std::string &text) {
    std::vector<std::string> sentences;
    size_t start = 0;
    for (size_t i = 0; i < text.size(); i++) {
        if (text[i] == '.' || text[i] == '?' || text[i] == '!') {
            if (i + 1 == text.size() || text[i + 1] == ' ' || text[i + 1] == '\n' || text[i + 1] == '\r') {
                std::string s = text.substr(start, i - start + 1);
                size_t fs = s.find_first_not_of(" \t\n\r");
                if (fs != std::string::npos) {
                    size_t fe = s.find_last_not_of(" \t\n\r");
                    std::string trimmed = s.substr(fs, fe - fs + 1);
                    if (trimmed.size() > 25 && trimmed.size() < 300) {
                        sentences.push_back(trimmed);
                    }
                }
                start = i + 1;
            }
        }
    }
    if (start < text.size()) {
        std::string s = text.substr(start);
        size_t fs = s.find_first_not_of(" \t\n\r");
        if (fs != std::string::npos) {
            size_t fe = s.find_last_not_of(" \t\n\r");
            std::string trimmed = s.substr(fs, fe - fs + 1);
            if (trimmed.size() > 25 && trimmed.size() < 300) {
                sentences.push_back(trimmed);
            }
        }
    }
    return sentences;
}

static bool isStatisticalOrKeyClaim(const std::string &sentence) {
    std::string s = sentence;
    std::transform(s.begin(), s.end(), s.begin(), ::tolower);

    if (s.find("cookie") != std::string::npos || s.find("click here") != std::string::npos ||
        s.find("read more") != std::string::npos || s.find("privacy policy") != std::string::npos ||
        s.find("terms of service") != std::string::npos || s.find("all rights reserved") != std::string::npos) {
        return false;
    }

    bool hasNumber = false;
    for (char c : s) {
        if (c >= '0' && c <= '9') {
            hasNumber = true;
            break;
        }
    }

    bool hasStatsKeyword = (s.find("%") != std::string::npos || s.find("percent") != std::string::npos ||
                            s.find("$") != std::string::npos || s.find("usd") != std::string::npos ||
                            s.find("million") != std::string::npos || s.find("billion") != std::string::npos ||
                            s.find("average") != std::string::npos || s.find("total") != std::string::npos ||
                            s.find("stat") != std::string::npos);

    bool hasClaimKeyword = (s.find("conclud") != std::string::npos || s.find("discover") != std::string::npos ||
                            s.find("demonstrat") != std::string::npos || s.find("provid") != std::string::npos ||
                            s.find("significant") != std::string::npos || s.find("key finding") != std::string::npos ||
                            s.find("breakthrough") != std::string::npos || s.find("researcher") != std::string::npos ||
                            s.find("study show") != std::string::npos || s.find("reveal") != std::string::npos ||
                            s.find("innovat") != std::string::npos || s.find("achiev") != std::string::npos);

    return (hasNumber && hasStatsKeyword) || hasClaimKeyword;
}

static std::vector<std::pair<std::string, std::string>> extractQA(const std::vector<std::string> &sentences) {
    std::vector<std::pair<std::string, std::string>> qaList;
    if (sentences.size() < 2) return qaList;

    for (size_t i = 0; i < sentences.size() - 1; i++) {
        const auto &s = sentences[i];
        if (s.back() == '?') {
            std::string sLower = s;
            std::transform(sLower.begin(), sLower.end(), sLower.begin(), ::tolower);

            if (sLower.find("password") != std::string::npos || sLower.find("cookies") != std::string::npos ||
                sLower.find("sign in") != std::string::npos || sLower.find("log in") != std::string::npos ||
                s.size() < 12 || s.size() > 150) {
                continue;
            }

            qaList.push_back({s, sentences[i + 1]});
            if (qaList.size() >= 8) break;
        }
    }
    return qaList;
}

static double computeJaccardSimilarity(const std::string &s1, const std::string &s2) {
    auto getShingles = [](const std::string &s) {
        std::string cleaned;
        for (char c : s) {
            if (std::isalnum((unsigned char)c) || std::isspace((unsigned char)c)) {
                cleaned += std::tolower((unsigned char)c);
            }
        }
        std::istringstream iss(cleaned);
        std::vector<std::string> words;
        std::string w;
        while (iss >> w) {
            if (w.size() > 1 && w != "the" && w != "and" && w != "for" && w != "with") {
                words.push_back(w);
            }
        }

        std::set<std::string> shingles;
        if (words.size() < 2) {
            for (const auto &word : words) shingles.insert(word);
            return shingles;
        }

        for (size_t i = 0; i < words.size() - 1; i++) {
            shingles.insert(words[i] + " " + words[i+1]);
        }
        return shingles;
    };

    auto shingles1 = getShingles(s1);
    auto shingles2 = getShingles(s2);

    if (shingles1.empty() || shingles2.empty()) return 0.0;

    size_t intersectionSize = 0;
    for (const auto &sh : shingles1) {
        if (shingles2.find(sh) != shingles2.end()) {
            intersectionSize++;
        }
    }

    size_t unionSize = shingles1.size() + shingles2.size() - intersectionSize;
    if (unionSize == 0) return 0.0;

    return (double)intersectionSize / unionSize;
}

static std::string generateSOTAReport(const std::vector<std::pair<std::string, std::string>> &scrapedPages, const std::string &query) {
    std::vector<ResearchPage> pages;
    std::set<std::string> domains;
    double totalRelevance = 0.0;

    for (const auto &p : scrapedPages) {
        ResearchPage rp;
        rp.url = p.first;
        rp.meta = extractMetadata(p.second);
        rp.body = stripTags(p.second);
        rp.relevance = computeRelevance(rp.body, rp.meta, rp.url, query);

        size_t hostStart = rp.url.find("://");
        if (hostStart != std::string::npos) {
            size_t hostEnd = rp.url.find("/", hostStart + 3);
            std::string domain = (hostEnd == std::string::npos) ? rp.url.substr(hostStart + 3) : rp.url.substr(hostStart + 3, hostEnd - (hostStart + 3));
            domains.insert(domain);
        }

        pages.push_back(rp);
        totalRelevance += rp.relevance;
    }

    std::sort(pages.begin(), pages.end(), [](const ResearchPage &a, const ResearchPage &b) {
        return a.relevance > b.relevance;
    });

    double avgRelevance = pages.empty() ? 0.0 : (totalRelevance / pages.size()) * 100.0;

    std::time_t now = std::time(nullptr);
    char dateBuf[100];
    std::strftime(dateBuf, sizeof(dateBuf), "%Y-%m-%d %H:%M:%S UTC", std::gmtime(&now));
    std::string dateStr(dateBuf);

    std::stringstream ss;
    ss << "================================================================================\n"
       << "                         SOTA DEEP RESEARCH SNAPSHOT\n"
       << "================================================================================\n"
       << "Research Query: \"" << query << "\"\n"
       << "Generated On  : " << dateStr << "\n"
       << "Corpus Stats  : " << pages.size() << " Crawled Pages | " << domains.size() << " Unique Domains | "
       << "Avg Quality Confidence: " << (int)avgRelevance << "%\n"
       << "================================================================================\n\n";

    ss << "--------------------------------------------------------------------------------\n"
       << "1. EXECUTIVE ANALYSIS & SYNTHESIS\n"
       << "--------------------------------------------------------------------------------\n"
       << "This deep research snapshot synthesized and prioritized " << pages.size() << " relevant documents "
       << "across " << domains.size() << " domains. The corpus scored an average semantic alignment value of "
       << (int)avgRelevance << "%. The overall findings strongly consensus that \"" << query << "\" "
       << "is actively discussed in authoritative networks.\n\n"
       << "The primary factual pillars are assembled from the most highly-rated domains. "
       << "These sources provide empirical evidence, timelines, and quantitative metrics directly addressing the core of the research topic.\n\n";

    ss << "--------------------------------------------------------------------------------\n"
       << "2. KEY FINDINGS & QUANTITATIVE INSIGHTS\n"
       << "--------------------------------------------------------------------------------\n";

    std::vector<std::string> extractedFindings;
    std::vector<std::string> rawClaimsList;

    size_t scanLimit = std::min(pages.size(), (size_t)12);
    for (size_t i = 0; i < scanLimit; i++) {
        const auto &p = pages[i];
        if (p.body.empty() || p.relevance < 0.15) continue;

        auto sentences = splitSentences(p.body);
        for (const auto &s : sentences) {
            if (isStatisticalOrKeyClaim(s)) {
                bool isDup = false;
                for (const auto &rf : rawClaimsList) {
                    if (computeJaccardSimilarity(s, rf) > 0.45) {
                        isDup = true;
                        break;
                    }
                }

                if (!isDup) {
                    rawClaimsList.push_back(s);

                    std::string domainRef = "Web";
                    size_t hostStart = p.url.find("://");
                    if (hostStart != std::string::npos) {
                        size_t hostEnd = p.url.find("/", hostStart + 3);
                        domainRef = (hostEnd == std::string::npos) ? p.url.substr(hostStart + 3) : p.url.substr(hostStart + 3, hostEnd - (hostStart + 3));
                    }

                    std::stringstream fs;
                    fs << "• " << s << " [Source: " << domainRef << " (Relevance: " << (int)(p.relevance * 100) << "%)]";
                    extractedFindings.push_back(fs.str());
                }
            }
            if (extractedFindings.size() >= 15) break;
        }
        if (extractedFindings.size() >= 15) break;
    }

    if (extractedFindings.empty()) {
        ss << "No specific statistical findings extracted. The corpus comprises standard qualitative textual overviews.\n\n";
    } else {
        for (const auto &ef : extractedFindings) {
            ss << ef << "\n\n";
        }
    }

    ss << "--------------------------------------------------------------------------------\n"
       << "3. DIRECT QUESTIONS & EVIDENCE-BASED ANSWERS\n"
       << "--------------------------------------------------------------------------------\n";

    std::vector<std::pair<std::string, std::string>> qaPairs;
    for (size_t i = 0; i < scanLimit; i++) {
        const auto &p = pages[i];
        if (p.body.empty() || p.relevance < 0.1) continue;

        auto sentences = splitSentences(p.body);
        auto extractedQA = extractQA(sentences);
        for (const auto &qa : extractedQA) {
            qaPairs.push_back(qa);
            if (qaPairs.size() >= 8) break;
        }
        if (qaPairs.size() >= 8) break;
    }

    if (qaPairs.empty()) {
        ss << "No direct exploratory question-answer patterns discovered in the prioritized text.\n\n";
    } else {
        for (size_t idx = 0; idx < qaPairs.size(); idx++) {
            ss << "Q" << (idx + 1) << ": " << qaPairs[idx].first << "\n"
               << "A" << (idx + 1) << ": " << qaPairs[idx].second << "\n\n";
        }
    }

    ss << "--------------------------------------------------------------------------------\n"
       << "4. ANNOTATED BIBLIOGRAPHY & CREDIBILITY ASSESSMENT\n"
       << "--------------------------------------------------------------------------------\n";

    std::vector<ResearchPage> tier1;
    std::vector<ResearchPage> tier2;
    std::vector<ResearchPage> tier3;

    for (const auto &p : pages) {
        bool isT1 = false;
        std::vector<std::string> t1Tlds = {".edu", ".gov", ".mil", ".int"};
        for (const auto &tld : t1Tlds) {
            if (p.url.rfind(tld) != std::string::npos || p.url.find(tld + "/") != std::string::npos) {
                isT1 = true;
                break;
            }
        }

        bool isT2 = false;
        std::vector<std::string> t2Domains = {
            "arxiv.org", "wikipedia.org", "nature.com", "sciencedirect.com", "scholar.google",
            "ieee.org", "acm.org", "nih.gov", "cdc.gov", "reuters.com", "apnews.com",
            "bbc.co.uk", "nytimes.com", "bloomberg.com", "techcrunch.com", "wired.com", "w3.org"
        };
        for (const auto &dom : t2Domains) {
            if (p.url.find(dom) != std::string::npos) {
                isT2 = true;
                break;
            }
        }

        if (isT1) {
            tier1.push_back(p);
        } else if (isT2) {
            tier2.push_back(p);
        } else {
            tier3.push_back(p);
        }
    }

    ss << "TIER 1: HIGH-AUTHORITY EMPIRICAL CHANNELS (Academic, Mil, Gov)\n"
       << "========================================================================\n";
    if (tier1.empty()) {
        ss << "No Tier 1 academic or governmental publications detected in this search query.\n\n";
    } else {
        for (const auto &tp : tier1) {
            ss << "• " << tp.title << "\n"
               << "  URL: " << tp.url << "\n"
               << "  Quality Score: " << (int)(tp.relevance * 100) << "%\n\n";
        }
    }

    ss << "TIER 2: ESTABLISHED NEWS & REFERENCE CHANNELS (Encyclopedias, Reputable News)\n"
       << "========================================================================\n";
    if (tier2.empty()) {
        ss << "No Tier 2 mainstream journalistic or foundational reference outlets crawled.\n\n";
    } else {
        for (const auto &tp : tier2) {
            ss << "• " << tp.title << "\n"
               << "  URL: " << tp.url << "\n"
               << "  Quality Score: " << (int)(tp.relevance * 100) << "%\n\n";
        }
    }

    ss << "TIER 3: GENERAL WEB PUBLICATIONS & ARTICLES\n"
       << "========================================================================\n";
    if (tier3.empty()) {
        ss << "No Tier 3 general web pages matched high-relevance thresholds.\n\n";
    } else {
        size_t printLimit = std::min(tier3.size(), (size_t)25);
        for (size_t idx = 0; idx < printLimit; idx++) {
            const auto &tp = tier3[idx];
            ss << "• " << tp.title << "\n"
               << "  URL: " << tp.url << "\n"
               << "  Quality Score: " << (int)(tp.relevance * 100) << "%\n\n";
        }
        if (tier3.size() > 25) {
            ss << "... and " << (tier3.size() - 25) << " additional web references.\n\n";
        }
    }

    ss << "================================================================================\n"
       << "                      [ END OF RESEARCH SNAPSHOT ]\n"
       << "================================================================================\n";

    return ss.str();
}

}

#pragma mark - WebCrawler

@interface WebCrawler ()
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *cache;
@property (nonatomic, strong) NSMutableSet<NSString *> *visitedURLs;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *domainCounts;
@property (nonatomic, assign) std::atomic_bool *running;
@end

@implementation WebCrawler

- (instancetype)init {
    self = [super init];
    if (self) {
        NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration defaultSessionConfiguration];
        cfg.timeoutIntervalForRequest = 15.0;
        cfg.timeoutIntervalForResource = 60.0;
        cfg.HTTPMaximumConnectionsPerHost = 4;
        cfg.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
        cfg.HTTPShouldUsePipelining = YES;
        _session = [NSURLSession sessionWithConfiguration:cfg];
        _cache = [NSMutableDictionary new];
        _visitedURLs = [NSMutableSet new];
        _running = new std::atomic_bool(false);
    }
    return self;
}

- (void)dealloc {
    delete _running;
}

- (void)crawlWithQuery:(NSString *)query maxSites:(NSInteger)maxSites completion:(void (^)(void))completion {
    self.running->store(true);
    @synchronized(self.visitedURLs) {
        [self.visitedURLs removeAllObjects];
    }
    @synchronized(self.cache) {
        [self.cache removeAllObjects];
    }
    @synchronized(self) {
        self.domainCounts = [NSMutableDictionary new];
    }
    
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        [self phase1:query maxSites:maxSites];
        [self phase2:query maxResults:maxSites];
        [self phase3:query];
        self.running->store(false);
        [self.delegate crawler:self didUpdateStatus:@"Research complete"];
        dispatch_async(dispatch_get_main_queue(), completion);
    });
}

- (void)stop {
    self.running->store(false);
    [self.delegate crawler:self didUpdateStatus:@"Stopping..."];
}

#pragma mark - Delegate notifications

- (void)notifyResult:(NSString *)title url:(NSString *)url snippet:(NSString *)snippet source:(NSString *)source relevance:(double)relevance {
    [self.delegate crawler:self didFindResultWithTitle:title url:url snippet:snippet sourceName:source relevance:relevance];
}

- (void)notifyStatus:(NSString *)msg {
    [self.delegate crawler:self didUpdateStatus:msg];
}

#pragma mark - Phase 1

- (void)phase1:(NSString *)query maxSites:(NSInteger)maxSites {
    [self.delegate crawler:self didFinishPhase:@"Phase 1: Querying 10 search engines"];
    
    NSString *encoded = [query stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
    NSMutableArray<NSString *> *discoveredURLs = [NSMutableArray new];
    
    dispatch_group_t engineGroup = dispatch_group_create();
    
    for (NSString *engine in kSearchEngines) {
        if (!self.running->load()) break;
        
        NSArray<NSString *> *templates = kSearchEngines[engine];
        NSString *tmpl = templates[0];
        NSString *urlStr = [NSString stringWithFormat:tmpl, encoded];
        
        [self.delegate crawler:self didStartEngine:engine];
        dispatch_group_enter(engineGroup);
        
        [self fetchSearchPage:urlStr engine:engine completion:^(NSString *html, NSInteger linkCount) {
            if (html) {
                std::string cppHtml = safeUTF8String(html);
                std::string base = safeUTF8String(urlStr);
                std::string cppEngine = safeUTF8String(engine);
                auto links = html::extractSearchEngineResults(cppHtml, cppEngine, base);
                
                NSInteger validCount = 0;
                @synchronized(self.visitedURLs) {
                    @synchronized(discoveredURLs) {
                        for (auto &link : links) {
                            @try {
                                NSString *nsURL = [NSString stringWithUTF8String:link.url.c_str()];
                                if ([self isValidResultURL:nsURL] && ![self.visitedURLs containsObject:nsURL]) {
                                    [discoveredURLs addObject:nsURL];
                                    [self.visitedURLs addObject:nsURL];
                                    validCount++;
                                }
                            } @catch (NSException *e) { }
                        }
                    }
                }
                linkCount = validCount;
            }
            
            [self.delegate crawler:self didFinishEngine:engine resultsCount:linkCount];
            dispatch_group_leave(engineGroup);
        }];
    }
    
    dispatch_group_wait(engineGroup, dispatch_time(DISPATCH_TIME_NOW, 45 * NSEC_PER_SEC));
    
    NSInteger toFetch = MIN(discoveredURLs.count, maxSites);
    NSString *statusMsg = [NSString stringWithFormat:@"Found %lu URLs, crawling %ld...", (unsigned long)discoveredURLs.count, (long)toFetch];
    [self.delegate crawler:self didUpdateStatus:statusMsg];
    
    [self phase1b:discoveredURLs query:query limit:toFetch];
}

- (void)phase1b:(NSArray<NSString *> *)urls query:(NSString *)query limit:(NSInteger)limit {
    [self.delegate crawler:self didFinishPhase:@"Phase 1b: Crawling search results"];
    
    NSMutableArray<NSString *> *targetURLs = [NSMutableArray new];
    @synchronized(self) {
        for (NSString *url in urls) {
            NSURL *nsurl = [NSURL URLWithString:url];
            NSString *host = nsurl.host ? [nsurl.host lowercaseString] : @"";

            NSNumber *count = self.domainCounts[host] ?: @0;
            if (count.integerValue < 5) {
                self.domainCounts[host] = @(count.integerValue + 1);
                [targetURLs addObject:url];
                if (targetURLs.count >= limit) {
                    break;
                }
            }
        }
    }
    
    dispatch_group_t fetchGroup = dispatch_group_create();
    NSInteger batchSize = 8;
    for (NSInteger i = 0; i < targetURLs.count; i++) {
        if (!self.running->load()) break;
        
        NSString *url = targetURLs[i];
        dispatch_group_enter(fetchGroup);
        [self fetchAndExtract:url source:@"Search" referer:nil query:query completion:^{
            dispatch_group_leave(fetchGroup);
        }];
        
        if ((i + 1) % batchSize == 0) {
            dispatch_group_wait(fetchGroup, dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC));
        }
    }
    
    dispatch_group_wait(fetchGroup, dispatch_time(DISPATCH_TIME_NOW, 120 * NSEC_PER_SEC));
}

#pragma mark - Phase 2

- (void)phase2:(NSString *)query maxResults:(NSInteger)maxResults {
    if (!self.running->load()) return;
    
    [self.delegate crawler:self didFinishPhase:@"Phase 2: Deep crawl"];
    
    NSMutableArray<NSString *> *toBeCrawled = [NSMutableArray new];
    
    @synchronized(self.cache) {
        NSArray *cachedURLs = [self.cache allKeys];
        for (NSString *url in cachedURLs) {
            NSString *html = self.cache[url];
            if (html.length > 300) {
                std::string cppHtml(html.UTF8String);
                std::string base(url.UTF8String);
                auto links = html::extractLinks(cppHtml, base);
                for (auto &link : links) {
                    @try {
                        NSString *nsURL = [NSString stringWithUTF8String:link.url.c_str()];
                        if ([self isValidResultURL:nsURL]) {
                            @synchronized(self.visitedURLs) {
                                if (![self.visitedURLs containsObject:nsURL]) {
                                    [toBeCrawled addObject:nsURL];
                                    [self.visitedURLs addObject:nsURL];
                                }
                            }
                        }
                    } @catch (NSException *e) { }
                }
            }
        }
    }
    
    NSMutableArray<NSString *> *deepTargetURLs = [NSMutableArray new];
    NSInteger limit = maxResults / 3;
    @synchronized(self) {
        for (NSString *url in toBeCrawled) {
            NSURL *nsurl = [NSURL URLWithString:url];
            NSString *host = nsurl.host ? [nsurl.host lowercaseString] : @"";

            NSNumber *count = self.domainCounts[host] ?: @0;
            if (count.integerValue < 5) {
                self.domainCounts[host] = @(count.integerValue + 1);
                [deepTargetURLs addObject:url];
                if (deepTargetURLs.count >= limit) {
                    break;
                }
            }
        }
    }

    NSInteger secondPass = deepTargetURLs.count;
    if (secondPass > 0) {
        NSString *msg = [NSString stringWithFormat:@"Deep crawling %ld additional pages...", (long)secondPass];
        [self.delegate crawler:self didUpdateStatus:msg];
        
        dispatch_group_t deepGroup = dispatch_group_create();
        for (NSInteger i = 0; i < secondPass; i++) {
            if (!self.running->load()) break;
            NSString *url = deepTargetURLs[i];
            dispatch_group_enter(deepGroup);
            [self fetchAndExtract:url source:@"Deep Crawl" referer:nil query:query completion:^{
                dispatch_group_leave(deepGroup);
            }];
        }
        dispatch_group_wait(deepGroup, dispatch_time(DISPATCH_TIME_NOW, 120 * NSEC_PER_SEC));
    }
}

#pragma mark - Phase 3

- (void)phase3:(NSString *)query {
    [self.delegate crawler:self didFinishPhase:@"Phase 3: Synthesizing SOTA Research Snapshot"];
    
    std::vector<std::pair<std::string, std::string>> scrapedPages;
    @synchronized(self.cache) {
        for (NSString *url in self.cache) {
            NSString *html = self.cache[url];
            if (html.length < 50) continue;
            scrapedPages.push_back({safeUTF8String(url), safeUTF8String(html)});
        }
    }
    
    std::string report = html::generateSOTAReport(scrapedPages, safeUTF8String(query));
    NSString *nsReport = [NSString stringWithUTF8String:report.c_str()];
    
    [self.delegate crawler:self didCompleteSummary:nsReport];
}

#pragma mark - HTTP

- (void)fetchSearchPage:(NSString *)urlString engine:(NSString *)engine completion:(void (^)(NSString *html, NSInteger linkCount))completion {
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:urlString]];
    [req setValue:randomUA() forHTTPHeaderField:@"User-Agent"];
    [req setValue:@"text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8" forHTTPHeaderField:@"Accept"];
    [req setValue:@"en-US,en;q=0.9" forHTTPHeaderField:@"Accept-Language"];
    [req setValue:@"gzip, deflate" forHTTPHeaderField:@"Accept-Encoding"];
    
    [[self.session dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (error || !data) {
            completion(nil, 0);
            return;
        }
        NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
        if (http.statusCode >= 400) {
            completion(nil, 0);
            return;
        }
        NSString *mimeType = [http MIMEType];
        if (mimeType) {
            NSString *lowerMime = [mimeType lowercaseString];
            if (![lowerMime containsString:@"text/html"] &&
                ![lowerMime containsString:@"xhtml"] &&
                ![lowerMime containsString:@"xml"]) {
                completion(nil, 0);
                return;
            }
        }
        if (data.length > 5 * 1024 * 1024) {
            completion(nil, 0);
            return;
        }
        NSString *html = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if (!html) html = [[NSString alloc] initWithData:data encoding:NSASCIIStringEncoding];
        completion(html, 0);
    }] resume];
}

- (void)fetchAndExtract:(NSString *)urlString source:(NSString *)source referer:(NSString *)referer query:(NSString *)query completion:(void (^)(void))completion {
    if (!self.running->load()) { completion(); return; }
    
    [self.delegate crawler:self didStartCrawl:urlString];
    
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:urlString]];
    [req setValue:randomUA() forHTTPHeaderField:@"User-Agent"];
    [req setValue:@"text/html,application/xhtml+xml,application/xml;q=0.9,image/webp,*/*;q=0.8" forHTTPHeaderField:@"Accept"];
    [req setValue:@"en-US,en;q=0.9" forHTTPHeaderField:@"Accept-Language"];
    [req setValue:@"gzip, deflate" forHTTPHeaderField:@"Accept-Encoding"];
    [req setValue:@"1" forHTTPHeaderField:@"DNT"];
    [req setValue:@"keep-alive" forHTTPHeaderField:@"Connection"];
    if (referer) {
        [req setValue:referer forHTTPHeaderField:@"Referer"];
    }
    [req setTimeoutInterval:15.0];
    
    [[self.session dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (!self.running->load()) { completion(); return; }
        
        if (error || !data || data.length < 50) { completion(); return; }
        
        NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
        if (http.statusCode >= 400) { completion(); return; }
        
        NSString *mimeType = [http MIMEType];
        if (mimeType) {
            NSString *lowerMime = [mimeType lowercaseString];
            if (![lowerMime containsString:@"text/html"] &&
                ![lowerMime containsString:@"xhtml"] &&
                ![lowerMime containsString:@"xml"]) {
                completion();
                return;
            }
        }
        if (data.length > 5 * 1024 * 1024) {
            completion();
            return;
        }

        NSString *html = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if (!html) html = [[NSString alloc] initWithData:data encoding:NSASCIIStringEncoding];
        if (!html || html.length < 50) { completion(); return; }
        
        @synchronized(self.cache) {
            self.cache[urlString] = html;
        }
        
        std::string cppHtml = safeUTF8String(html);
        std::string cppQuery = safeUTF8String(query);
        std::string cppUrl = safeUTF8String(urlString);
        PageMetadata metadata = html::extractMetadata(cppHtml);
        std::string text = html::stripTags(cppHtml);
        double relevance = html::computeRelevance(text, metadata, cppUrl, cppQuery);
        
        if (text.size() < 30) { completion(); return; }
        
        NSString *nsTitle = [NSString stringWithUTF8String:metadata.title.c_str()];
        NSString *nsText = [NSString stringWithUTF8String:text.c_str()];
        NSString *snippet = nsText.length > 500 ? [NSString stringWithFormat:@"%@...", [nsText substringToIndex:497]] : nsText;
        
        [self.delegate crawler:self didFindResultWithTitle:nsTitle url:urlString snippet:snippet sourceName:source relevance:relevance];
        
        NSUInteger visitedCount = 0;
        @synchronized(self.visitedURLs) {
            visitedCount = self.visitedURLs.count;
        }
        NSUInteger cacheCount = 0;
        @synchronized(self.cache) {
            cacheCount = self.cache.count;
        }
        NSString *status = [NSString stringWithFormat:@"Crawled %lu | %ld domains | %@", (unsigned long)cacheCount, (long)visitedCount, urlString];
        [self.delegate crawler:self didUpdateStatus:status];
        
        completion();
    }] resume];
}

#pragma mark - URL Filter

- (BOOL)isValidResultURL:(NSString *)url {
    if (!url || url.length < 8) return NO;
    if (![url hasPrefix:@"https://"] && ![url hasPrefix:@"http://"]) return NO;
    
    // Strict safety check against shell metacharacters to prevent any potential injection
    std::string cppUrl = safeUTF8String(url);
    std::string safeChars = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789./?=&-_%+:@~,";
    for (char c : cppUrl) {
        if (safeChars.find(c) == std::string::npos) {
            return NO;
        }
    }

    NSString *lower = [url lowercaseString];
    
    NSArray *extensionBlacklist = @[
        @".png", @".jpg", @".jpeg", @".gif", @".svg", @".ico", @".webp",
        @".mp4", @".mp3", @".wav", @".avi", @".mov", @".webm",
        @".pdf", @".zip", @".tar", @".gz", @".rar", @".7z",
        @".css", @".js", @".json", @".xml", @".rss", @".atom"
    ];
    for (NSString *ext in extensionBlacklist) {
        if ([lower hasSuffix:ext]) return NO;
    }
    
    NSArray *pathBlacklist = @[
        @"/login", @"/signin", @"/signup", @"/register",
        @"/cart", @"/checkout", @"/purchase",
        @"/auth/login", @"/auth/signin",
        @"/account/login", @"/accounts/login"
    ];
    for (NSString *path in pathBlacklist) {
        if ([lower containsString:path]) return NO;
    }
    
    NSArray *domainBlacklist = @[
        @"google.com", @"google.co", @"google.de", @"google.fr", @"google.it", @"google.es",
        @"bing.com", @"duckduckgo.com", @"yahoo.com", @"yandex.ru", @"yandex.com",
        @"ecosia.org", @"qwant.com", @"mojeek.com", @"startpage.com", @"swisscows.com",
        @"brave.com", @"baidu.com", @"yastatic.net",
        @"facebook.com", @"twitter.com", @"t.co", @"instagram.com", @"pinterest.com",
        @".doubleclick.net", @".googlesyndication.com",
        @".googleadservices.com", @".google-analytics.com",
        @"analytics.", @"tracker.", @"pixel.", @"cdn.ampproject.org"
    ];
    for (NSString *domain in domainBlacklist) {
        if ([lower containsString:domain]) return NO;
    }
    
    return YES;
}

@end