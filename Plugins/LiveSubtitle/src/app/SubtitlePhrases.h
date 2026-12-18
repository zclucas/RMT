#pragma once

#include <algorithm>
#include <cstdint>
#include <string>
#include <string_view>

// 每次传入当前识别流的完整文本。换行只移动已提交位置，不丢弃声学上下文。
class SubtitlePhrases {
    using View = std::wstring_view;
    static constexpr View stops = L"。！？!?；;…";
    static constexpr View breaks = L"，、,：:";
    static constexpr View separators = L" \t，。！？、…；：,.!?:;";
    size_t committed{};
    std::wstring shown;
    bool paused{};
    int64_t started{}, changed{};
    double pace = 4.0; // 每秒等效汉字数，两个窄字符约占一个汉字宽度

    static int Width(View text) {
        int width = 0;
        for (wchar_t c : text) width += c < 0x2e80 ? 1 : 2;
        return width;
    }

    static bool Numeric(View s, size_t i) {
        auto digit = [](wchar_t c) { return c >= L'0' && c <= L'9'; };
        return i && i + 1 < s.size() && digit(s[i-1]) && digit(s[i+1]);
    }

    // 句号后的引号、括号属于上一句；缩写和小数不作为句界。
    static constexpr View closing = L"”’」』》】）)\"";
    static bool Period(View s, size_t pos) {
        if (Numeric(s, pos)) return false;
        if (pos + 1 < s.size() && s[pos+1] != L' ' && closing.find(s[pos+1]) == View::npos)
            return false;
        auto start = s.find_last_of(L" \t", pos);
        start = start == View::npos ? 0 : start + 1;
        const auto word = s.substr(start, pos - start);
        return !(word.size() == 1 && word.front() >= L'A' && word.front() <= L'Z')
            && word != L"Mr" && word != L"Mrs" && word != L"Ms" && word != L"Dr"
            && word != L"e.g" && word != L"i.e" && word != L"U.S";
    }

    static std::wstring EnglishWord(View s, bool first) {
        constexpr View delim = L" \t，。！？、…；：,.!?:;“”\"";
        auto start = s.find_first_not_of(delim);
        if (start == View::npos) return {};
        size_t end = s.find_last_not_of(delim) + 1;
        if (first) end = std::min(end, s.find_first_of(delim, start));
        else {
            const auto before = s.find_last_of(delim, end-1);
            if (before != View::npos) start = before + 1;
        }
        if (end-start > 12) return {};
        std::wstring word(s.substr(start, end-start));
        for (auto& c : word) if (c >= L'A' && c <= L'Z') c += L'a' - L'A';
        return word;
    }

    // 只延迟定稿，原文和预译照常输出。弱停顿不能截断常见英文搭配。
    static bool NeedsMore(View s) {
        if (s.empty() || s.find_last_of(L"!?！？") == s.size()-1) return false;
        const auto word = EnglishWord(s, false);
        if (word.empty()) return false;
        constexpr View open = L" a an the my your our their his her its i we they "
                              L" because if when while and or but to of for with from at into ";
        const auto key = L" " + word + L" ";
        if (open.find(key) != View::npos) return true;
        // love、need 等也可以是名词，限定在主语或助动词后，避免合并两个完整句子。
        constexpr View verbs = L" love like want need feel hear ";
        if (verbs.find(key) == View::npos) return false;
        const auto end = s.find_last_not_of(separators);
        if (end == View::npos || end + 1 <= word.size()) return false;
        const auto before = EnglishWord(s.substr(0, end + 1 - word.size()), false);
        constexpr View subjects = L" i we you they to really still always will would just ";
        return !before.empty() && subjects.find(L" " + before + L" ") != View::npos;
    }

    // 识别器有时在拖音后补句号。仅当后文明确接续时去掉，原始下标保持不变。
    static bool JoinAt(View s, size_t pos) {
        if (pos + 1 >= s.size() || !NeedsMore(s.substr(0,pos))) return false;
        const auto next = EnglishWord(s.substr(pos+1), true);
        constexpr View objects = L" the a an my your his her its our their this that these those you me us them how what to ";
        return !next.empty() && objects.find(L" " + next + L" ") != View::npos;
    }

    static std::wstring Display(View s) {
        std::wstring out;
        for (size_t i = 0; i < s.size(); ++i) {
            auto c = s[i];
            if (View(L".。,，").find(c) != View::npos && JoinAt(s,i)) c = L' ';
            if (c != L' ' || (!out.empty() && out.back() != L' ')) out += c;
        }
        if (!out.empty() && out.back() == L' ') out.pop_back();
        return out;
    }

    static size_t Cut(View s, bool fast) {
        // 拉丁字母通常比汉字窄，给完整英文从句多留几个词的位置。
        const auto sample = s.substr(0,32);
        const bool latin = sample.size() >= 12 && std::all_of(sample.begin(), sample.end(),
            [](wchar_t c) { return c < 0x2e80 || c == L'，' || c == L'。'; });
        const int limit = latin ? (fast ? 56 : 64) : (fast ? 36 : 44);
        int width = 0;
        size_t word = 0, comma = 0, fallback = 0;
        for (size_t i = 0; i < s.size(); ++i) {
            const auto c = s[i];
            width += c < 0x2e80 ? 1 : 2;
            if (View(L".。,，").find(c) != View::npos && JoinAt(s,i)) continue;
            if (stops.find(c) != View::npos || (c == L'.' && Period(s, i))) {
                size_t end = i + 1;
                while (end < s.size() && (stops.find(s[end]) != View::npos ||
                       closing.find(s[end]) != View::npos || s[end] == L'.')) ++end;
                if (s.find_first_not_of(separators, end) != View::npos) return end;
                return 0;
            }
            if (width >= 12 && breaks.find(c) != View::npos && !Numeric(s,i)) {
                size_t end = i + 1;
                while (end < s.size() && closing.find(s[end]) != View::npos) ++end;
                if (Width(s.substr(end, 6)) >= 6) comma = end;
            }
            // 留出后文再按长度拆分，避免一个字或半个单词单独成行。
            if (width >= 12 && width <= limit) {
                if (c == L' ' && !NeedsMore(s.substr(0,i))) word = i;
                if (c >= 0x2e80 && !(c >= 0xd800 && c <= 0xdbff)
                    && i+1 < s.size() && separators.find(s[i+1]) == View::npos
                    && closing.find(s[i+1]) == View::npos)
                    fallback = i+1;
            }
            if (comma && width >= (latin ? limit : (fast ? 30 : 36))) return comma;
            if (width >= limit + 6) {
                if (word && (!fallback || word > fallback)) return word;
                if (fallback) return fallback;
                if (c == L' ' && s.size() > i+5) return i;
            }
        }
        return 0;
    }

public:
    void Reset() {
        committed = 0;
        paused = false;
        // 停顿后降低上一段语速的权重，避免快段的切分阈值持续影响慢段。
        pace = 4.0 + (pace - 4.0) * 0.5;
        shown.clear();
    }

    template<class Report>
    void Update(View all, int64_t ms, bool endpoint, bool force, Report report) {
        if (all.size() < committed) Reset();
        while (committed < all.size() && separators.find(all[committed]) != View::npos)
            ++committed;
        auto s = all.substr(committed);
        if (s.empty()) return;
        // 换气后继续唱时，用上一轮的稳定文本划界，短拖音仍合并。
        if (paused && !shown.empty() && !NeedsMore(shown) && s.size() > shown.size() && s.starts_with(shown)
            && ms - changed >= (pace < 3.2 ? 1440 : 960) && Width(shown) >= 14) {
            auto next = s.find_first_not_of(L" \t", shown.size());
            if (next != View::npos && separators.find(s[next]) == View::npos
                && (next > shown.size() || shown.back() >= 0x2e80)) {
                report(Display(shown), false);
                committed += next;
                s.remove_prefix(next);
                shown.clear();
            }
        }
        paused = endpoint;
        if (shown.empty()) started = ms;
        if (s != shown) {
            if (!shown.empty() && ms > changed && s.starts_with(shown)) {
                double rate = Width(s.substr(shown.size())) * 500.0 / (ms - changed);
                pace = 0.65 * pace + 0.35 * std::clamp(rate, 0.5, 12.0);
            }
            changed = ms;
        }
        const bool fast = pace >= 5.0;
        while (auto cut = Cut(s, fast)) {
            report(Display(s.substr(0,cut)), false);
            committed += cut;
            while (committed < all.size() && separators.find(all[committed]) != View::npos)
                ++committed;
            shown.clear();
            started = changed = ms;
            s = all.substr(committed);
            if (s.empty()) return;
        }
        auto last = s.find_last_not_of(closing);
        const bool stop = last != View::npos && (stops.find(s[last]) != View::npos
            || (s[last] == L'.' && Period(s, last)));
        const bool clause = breaks.find(s.back()) != View::npos && Width(s) >= 10;
        // 依据音频时间而非线程耗时，短词和慢唱允许跨过较长的空白。
        int wait = fast ? 320 : (pace < 3.2 ? 1050 : 680);
        if (Width(s) < 8) wait = std::max(wait, 1100);
        if (clause) wait = pace < 3.2 ? 680 : 320;
        const bool incomplete = NeedsMore(s);
        if (incomplete) wait = 1600;
        const bool finish = force || (endpoint && ((stop && !incomplete) || ms - changed >= wait))
            || (ms - started >= 8500 && Width(s) >= 16 && ms - changed >= wait);
        if (finish || s != shown) report(Display(s), !finish);
        if (finish) {
            committed = all.size();
            shown.clear();
        } else shown = s;
    }

    bool Active() const { return !shown.empty(); }
};
