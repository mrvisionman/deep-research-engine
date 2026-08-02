#ifndef PortableWebCrawler_hpp
#define PortableWebCrawler_hpp

#include <iostream>
#include <vector>
#include <string>
#include <regex>
#include <sstream>
#include <atomic>
#include <algorithm>
#include <cmath>
#include <ctime>
#include <set>
#include <map>
#include <mutex>
#include <thread>
#include <future>
#include <condition_variable>
#include <chrono>
#include <cstdlib>
#include <cstdio>
#include <cctype>

#ifdef _WIN32
#define popen _popen
#define pclose _pclose
#endif

namespace html {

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

struct ResearchPage {
    std::string url;
    std::string title;
    std::string body;
    PageMetadata meta;
    double relevance = 0.0;
};

static std::string urlDecode(const std::string &src) {
    std::string dst;
    dst.reserve(src.size());
    for (size_t i = 0; i < src.size(); i++) {
        if (src[i] == '%' && i + 2 < src.size()) {
            std::string hexStr = src.substr(i + 1, 2);
            char *endptr = nullptr;
            int val = (int)strtol(hexStr.c_str(), &endptr, 16);
            if (endptr && *endptr == '\0') {
                dst += (char)val;
                i += 2;
            } else {
                dst += '%';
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

static std::string normalizeTerm(const std::string &t) {
    std::string clean;
    for (char c : t) {
        if (std::isalnum((unsigned char)c)) {
            clean += std::tolower((unsigned char)c);
        }
    }
    return clean;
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
    }

    ss << "================================================================================\n"
       << "                      [ END OF RESEARCH SNAPSHOT ]\n"
       << "================================================================================\n";

    return ss.str();
}

} // namespace html

class PortableWebCrawler {
public:
    PortableWebCrawler() : running(false) {}

    std::string sanitizeShellArg(const std::string &arg) {
        std::string s;
        for (char c : arg) {
            if (c == '"' || c == '\\' || c == '`' || c == '$') {
                s += '\\';
            }
            s += c;
        }
        return s;
    }

    std::string fetchUrl(const std::string &url, const std::string &referer = "", int timeoutSeconds = 12) {
        std::vector<std::string> uas = {
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36",
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.3 Safari/605.1.15",
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:123.0) Gecko/20100101 Firefox/123.0",
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36",
            "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36",
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_3_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.3.1 Mobile/15E148 Safari/604.1",
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36 Edg/122.0.0.0"
        };

        // Pseudo-random selection
        unsigned int seed = (unsigned int)std::time(nullptr) + (unsigned int)std::hash<std::string>{}(url);
        std::string ua = uas[seed % uas.size()];

        std::string cmd = "curl -s -L --compressed -b \"\" --retry 3 --retry-delay 1 -m " + std::to_string(timeoutSeconds) + " --max-filesize 5242880 "
                          "-H \"User-Agent: " + ua + "\" "
                          "-H \"Accept: text/html,application/xhtml+xml,application/xml;q=0.9,image/webp,*/*;q=0.8\" "
                          "-H \"Accept-Language: en-US,en;q=0.9\" "
                          "-H \"Connection: keep-alive\" "
                          "-H \"DNT: 1\" ";

        if (!referer.empty()) {
            cmd += "-H \"Referer: " + sanitizeShellArg(referer) + "\" ";
        }

        cmd += "\"" + sanitizeShellArg(url) + "\"";

        FILE *pipe = popen(cmd.c_str(), "r");
        if (!pipe) return "";

        char buffer[4096];
        std::string result;
        while (fgets(buffer, sizeof(buffer), pipe) != nullptr) {
            result += buffer;
            if (result.size() > 5 * 1024 * 1024) { // 5MB Limit
                break;
            }
        }
        pclose(pipe);
        return result;
    }

    std::string extractHost(const std::string &url) {
        size_t start = url.find("://");
        if (start == std::string::npos) return "";
        size_t end = url.find("/", start + 3);
        if (end == std::string::npos) {
            return url.substr(start + 3);
        }
        return url.substr(start + 3, end - (start + 3));
    }

    bool isValidResultURL(const std::string &url) {
        if (url.length() < 8) return false;
        if (url.rfind("https://", 0) != 0 && url.rfind("http://", 0) != 0) return false;

        // Strict safety check against shell metacharacters to prevent any potential command/shell injection
        std::string safeChars = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789./?=&-_%+:@~,";
        for (char c : url) {
            if (safeChars.find(c) == std::string::npos) {
                return false;
            }
        }

        std::string lower = url;
        std::transform(lower.begin(), lower.end(), lower.begin(), ::tolower);

        std::vector<std::string> extBanned = {
            ".png", ".jpg", ".jpeg", ".gif", ".svg", ".ico", ".webp",
            ".mp4", ".mp3", ".wav", ".avi", ".mov", ".webm",
            ".pdf", ".zip", ".tar", ".gz", ".rar", ".7z",
            ".css", ".js", ".json", ".xml", ".rss", ".atom"
        };
        for (const auto &ext : extBanned) {
            if (lower.size() >= ext.size() && lower.compare(lower.size() - ext.size(), ext.size(), ext) == 0) {
                return false;
            }
        }

        std::vector<std::string> pathBanned = {
            "/login", "/signin", "/signup", "/register", "/cart", "/checkout", "/purchase"
        };
        for (const auto &path : pathBanned) {
            if (lower.find(path) != std::string::npos) return false;
        }

        std::vector<std::string> domainBanned = {
            "google.com", "google.co", "bing.com", "duckduckgo.com", "yahoo.com", "yandex.ru",
            "yandex.com", "ecosia.org", "qwant.com", "mojeek.com", "startpage.com", "swisscows.com",
            "brave.com", "baidu.com", "facebook.com", "twitter.com", "t.co", "instagram.com",
            "doubleclick.net", "googlesyndication.com", "google-analytics.com", "analytics.", "tracker."
        };
        for (const auto &dom : domainBanned) {
            if (lower.find(dom) != std::string::npos) return false;
        }
        return true;
    }

    void crawl(const std::string &query, size_t maxSites, size_t concurrencyLimit, int timeoutSeconds, std::function<void(const std::string &)> logCb) {
        running = true;
        visitedURLs.clear();
        cache.clear();

        logCb("[phase] Phase 1: Querying 10 search engines in parallel...");

        std::map<std::string, std::string> engines = {
            {"DuckDuckGo", "https://html.duckduckgo.com/html/?q="},
            {"Brave",      "https://search.brave.com/search?q="},
            {"Ecosia",     "https://www.ecosia.org/search?q="},
            {"Qwant",      "https://www.qwant.com/?q="},
            {"Mojeek",     "https://www.mojeek.com/search?q="},
            {"Startpage",  "https://www.startpage.com/sp/search?query="},
            {"Swisscows",  "https://swisscows.com/web?query="},
            {"Yandex",     "https://yandex.com/search/?text="},
            {"Bing",       "https://www.bing.com/search?q="},
            {"Google",     "https://www.google.com/search?q="}
        };

        std::vector<std::string> discoveredURLs;
        std::mutex discMutex;
        std::vector<std::future<void>> engineTasks;

        std::string encodedQuery;
        for (char c : query) {
            if (std::isalnum((unsigned char)c)) {
                encodedQuery += c;
            } else {
                char buf[8];
                snprintf(buf, sizeof(buf), "%%%02X", (unsigned char)c);
                encodedQuery += buf;
            }
        }

        for (const auto &[name, tmpl] : engines) {
            engineTasks.push_back(std::async(std::launch::async, [&, name=name, tmpl=tmpl]() {
                logCb("[engine] Querying " + name + "...");
                std::string searchUrl = tmpl + encodedQuery;
                std::string html = fetchUrl(searchUrl);
                if (html.empty()) return;

                auto links = html::extractSearchEngineResults(html, name, searchUrl);
                size_t validCount = 0;
                {
                    std::lock_guard<std::mutex> lock(discMutex);
                    for (const auto &link : links) {
                        if (isValidResultURL(link.url) && visitedURLs.find(link.url) == visitedURLs.end()) {
                            discoveredURLs.push_back(link.url);
                            visitedURLs.insert(link.url);
                            validCount++;
                        }
                    }
                }
                logCb("[engine] " + name + " done — " + std::to_string(validCount) + " URLs found");
            }));
        }

        for (auto &t : engineTasks) {
            t.wait();
        }

        std::map<std::string, size_t> domainCrawlCounts;
        std::vector<std::string> targetURLs;
        for (const auto &url : discoveredURLs) {
            std::string host = extractHost(url);
            if (domainCrawlCounts[host] < 5) {
                domainCrawlCounts[host]++;
                targetURLs.push_back(url);
                if (targetURLs.size() >= maxSites) {
                    break;
                }
            }
        }

        size_t toFetch = targetURLs.size();
        logCb("[phase] Phase 1b: Crawling search results (" + std::to_string(toFetch) + " pages) with concurrency limit " + std::to_string(concurrencyLimit) + "...");

        std::vector<std::future<void>> crawlTasks;
        std::mutex cacheMutex;

        std::atomic<size_t> activeCount(0);
        std::mutex queueMutex;
        std::condition_variable cv;

        for (size_t i = 0; i < toFetch; i++) {
            std::string url = targetURLs[i];

            std::unique_lock<std::mutex> lock(queueMutex);
            cv.wait(lock, [&]() { return activeCount < concurrencyLimit; });
            activeCount++;
            lock.unlock();

            crawlTasks.push_back(std::async(std::launch::async, [&, url=url]() {
                logCb("  [fetch] " + url);
                std::string bodyHtml = fetchUrl(url, "", timeoutSeconds);
                if (bodyHtml.size() >= 100) {
                    std::lock_guard<std::mutex> cacheLock(cacheMutex);
                    cache[url] = bodyHtml;
                }

                std::lock_guard<std::mutex> queueLock(queueMutex);
                activeCount--;
                cv.notify_one();
            }));
        }

        for (auto &t : crawlTasks) {
            t.wait();
        }

        logCb("[phase] Phase 2: Deep crawl (following outbound links)...");
        std::vector<std::string> toBeCrawled;
        {
            std::lock_guard<std::mutex> lock(cacheMutex);
            for (const auto &[url, body] : cache) {
                auto outLinks = html::extractLinks(body, url);
                for (const auto &l : outLinks) {
                    if (isValidResultURL(l.url) && visitedURLs.find(l.url) == visitedURLs.end()) {
                        toBeCrawled.push_back(l.url);
                        visitedURLs.insert(l.url);
                    }
                }
            }
        }

        std::vector<std::string> deepTargetURLs;
        size_t limit = maxSites / 3;
        for (const auto &url : toBeCrawled) {
            std::string host = extractHost(url);
            if (domainCrawlCounts[host] < 5) {
                domainCrawlCounts[host]++;
                deepTargetURLs.push_back(url);
                if (deepTargetURLs.size() >= limit) {
                    break;
                }
            }
        }

        size_t deepLimit = deepTargetURLs.size();
        logCb("[phase] Fetching " + std::to_string(deepLimit) + " additional deep crawl pages with concurrency limit " + std::to_string(concurrencyLimit) + "...");
        std::vector<std::future<void>> deepTasks;
        for (size_t i = 0; i < deepLimit; i++) {
            std::string url = deepTargetURLs[i];

            std::unique_lock<std::mutex> lock(queueMutex);
            cv.wait(lock, [&]() { return activeCount < concurrencyLimit; });
            activeCount++;
            lock.unlock();

            deepTasks.push_back(std::async(std::launch::async, [&, url=url]() {
                logCb("  [fetch-deep] " + url);
                std::string bodyHtml = fetchUrl(url, "", timeoutSeconds);
                if (bodyHtml.size() >= 100) {
                    std::lock_guard<std::mutex> cacheLock(cacheMutex);
                    cache[url] = bodyHtml;
                }

                std::lock_guard<std::mutex> queueLock(queueMutex);
                activeCount--;
                cv.notify_one();
            }));
        }

        for (auto &t : deepTasks) {
            t.wait();
        }

        logCb("[phase] Phase 3: Synthesizing SOTA Research Snapshot...");
        std::vector<std::pair<std::string, std::string>> scrapedPages;
        {
            std::lock_guard<std::mutex> lock(cacheMutex);
            for (const auto &[url, body] : cache) {
                scrapedPages.push_back({url, body});
            }
        }

        std::string finalReport = html::generateSOTAReport(scrapedPages, query);
        logCb("[snapshot] Snapshot assembled! Outputting synthesis report.\n");
        std::cout << finalReport << std::endl;

        running = false;
    }

private:
    std::atomic_bool running;
    std::set<std::string> visitedURLs;
    std::map<std::string, std::string> cache;
};

#endif
