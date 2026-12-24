// phone_presets.h -- the screen-size preset list shared by the launcher and the
// runtime View > Screen Size menu (P4-PRESETS-JSON).
//
// The single source of truth is launcher/Resources/phone-presets.json, bundled
// next to the runtime binary by scripts/build_launcher.sh. The launcher parses
// it in Swift (PhonePreset.load in MacApkLauncherApp.swift); the runtime parses
// it here. Both apply the SAME acceptance rule, so one file yields one list:
//   * root object with a "presets" array;
//   * an entry needs a non-empty string "id" and "label" and integer "width" and
//     "height" >= 0 (0 x 0 is the Auto sentinel); anything else is dropped;
//   * a repeated "id" keeps the first entry.
// An empty or unreadable result falls back to Builtin(), which is identical to
// the shipped JSON (runtime/test/phone_presets/run.sh enforces that). Kept free
// of AppKit so a host test can compile it alone.
#pragma once

#include <cctype>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <set>
#include <sstream>
#include <string>
#include <vector>

namespace macapk {
namespace presets {

struct Preset {
    std::string id;
    std::string label;
    int width = 0;
    int height = 0;
    bool IsAuto() const { return width == 0 || height == 0; }
};

inline const std::vector<Preset>& Builtin() {
    static const std::vector<Preset> kList = {
        {"auto", "Auto  (biggest size this display supports)", 0, 0},
        {"480x800", "480 \xC3\x97 800  (6\" HDPI \xE2\x80\x94 phone default)", 480, 800},
        {"360x640", "360 \xC3\x97 640  (5\" MDPI)", 360, 640},
        {"360x780", "360 \xC3\x97 780  (6.5\" modern)", 360, 780},
        {"393x851", "393 \xC3\x97 851  (Pixel 7 logical)", 393, 851},
        {"412x915", "412 \xC3\x97 915  (Pixel 6 logical)", 412, 915},
        {"320x480", "320 \xC3\x97 480  (small legacy)", 320, 480},
        {"540x960", "540 \xC3\x97 960  (xHDPI)", 540, 960},
        {"720x1280", "720 \xC3\x97 1280 (720p HD)", 720, 1280},
        {"960x1600", "960 \xC3\x97 1600 (5:3 / 1600\xC3\x97" "960 landscape)", 960, 1600},
        {"1080x1920", "1080 \xC3\x97 1920 (1080p Full HD)", 1080, 1920},
        {"1200x1920", "1200 \xC3\x97 1920 (5:8 tablet)", 1200, 1920},
        {"1440x2560", "1440 \xC3\x97 2560 (2K QHD)", 1440, 2560},
    };
    return kList;
}

namespace detail {

struct Cursor {
    const std::string& s;
    size_t i = 0;
    bool ok = true;
    explicit Cursor(const std::string& text) : s(text) {}
    void Ws() { while (i < s.size() && std::isspace(static_cast<unsigned char>(s[i]))) ++i; }
    bool Eat(char c) { Ws(); if (i < s.size() && s[i] == c) { ++i; return true; } return false; }
};

inline void AppendUtf8(std::string* out, uint32_t cp) {
    if (cp < 0x80) out->push_back(static_cast<char>(cp));
    else if (cp < 0x800) {
        out->push_back(static_cast<char>(0xC0 | (cp >> 6)));
        out->push_back(static_cast<char>(0x80 | (cp & 0x3F)));
    } else if (cp < 0x10000) {
        out->push_back(static_cast<char>(0xE0 | (cp >> 12)));
        out->push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
        out->push_back(static_cast<char>(0x80 | (cp & 0x3F)));
    } else {
        out->push_back(static_cast<char>(0xF0 | (cp >> 18)));
        out->push_back(static_cast<char>(0x80 | ((cp >> 12) & 0x3F)));
        out->push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
        out->push_back(static_cast<char>(0x80 | (cp & 0x3F)));
    }
}

inline bool Hex4(const std::string& s, size_t at, uint32_t* out) {
    if (at + 4 > s.size()) return false;
    uint32_t v = 0;
    for (size_t k = 0; k < 4; ++k) {
        const char c = s[at + k];
        v <<= 4;
        if (c >= '0' && c <= '9') v |= static_cast<uint32_t>(c - '0');
        else if (c >= 'a' && c <= 'f') v |= static_cast<uint32_t>(c - 'a' + 10);
        else if (c >= 'A' && c <= 'F') v |= static_cast<uint32_t>(c - 'A' + 10);
        else return false;
    }
    *out = v;
    return true;
}

inline bool ParseString(Cursor& c, std::string* out) {
    c.Ws();
    if (c.i >= c.s.size() || c.s[c.i] != '"') return false;
    ++c.i;
    out->clear();
    while (c.i < c.s.size()) {
        const char ch = c.s[c.i++];
        if (ch == '"') return true;
        if (ch != '\\') { out->push_back(ch); continue; }
        if (c.i >= c.s.size()) return false;
        const char e = c.s[c.i++];
        switch (e) {
            case '"': out->push_back('"'); break;
            case '\\': out->push_back('\\'); break;
            case '/': out->push_back('/'); break;
            case 'b': out->push_back('\b'); break;
            case 'f': out->push_back('\f'); break;
            case 'n': out->push_back('\n'); break;
            case 'r': out->push_back('\r'); break;
            case 't': out->push_back('\t'); break;
            case 'u': {
                uint32_t cp = 0;
                if (!Hex4(c.s, c.i, &cp)) return false;
                c.i += 4;
                if (cp >= 0xD800 && cp <= 0xDBFF && c.i + 6 <= c.s.size() &&
                    c.s[c.i] == '\\' && c.s[c.i + 1] == 'u') {
                    uint32_t lo = 0;
                    if (Hex4(c.s, c.i + 2, &lo) && lo >= 0xDC00 && lo <= 0xDFFF) {
                        cp = 0x10000 + ((cp - 0xD800) << 10) + (lo - 0xDC00);
                        c.i += 6;
                    }
                }
                AppendUtf8(out, cp);
                break;
            }
            default: return false;
        }
    }
    return false;
}

// A scalar or nested value, reduced to what the preset rule needs.
struct Val {
    enum Kind { kOther, kString, kNumber } kind = kOther;
    std::string str;
    double num = 0;
};

inline bool SkipValue(Cursor& c, Val* v);

inline bool SkipContainer(Cursor& c, char open, char close) {
    if (!c.Eat(open)) return false;
    if (c.Eat(close)) return true;
    for (;;) {
        if (open == '{') {
            std::string key;
            if (!ParseString(c, &key) || !c.Eat(':')) return false;
        }
        Val ignored;
        if (!SkipValue(c, &ignored)) return false;
        if (c.Eat(',')) continue;
        return c.Eat(close);
    }
}

inline bool SkipValue(Cursor& c, Val* v) {
    c.Ws();
    if (c.i >= c.s.size()) return false;
    const char ch = c.s[c.i];
    if (ch == '"') { v->kind = Val::kString; return ParseString(c, &v->str); }
    if (ch == '{') { v->kind = Val::kOther; return SkipContainer(c, '{', '}'); }
    if (ch == '[') { v->kind = Val::kOther; return SkipContainer(c, '[', ']'); }
    if (ch == '-' || (ch >= '0' && ch <= '9')) {
        const char* begin = c.s.c_str() + c.i;
        char* end = nullptr;
        const double d = std::strtod(begin, &end);
        if (end == begin) return false;
        c.i += static_cast<size_t>(end - begin);
        v->kind = Val::kNumber;
        v->num = d;
        return true;
    }
    for (const char* lit : {"true", "false", "null"}) {
        const std::string l(lit);
        if (c.s.compare(c.i, l.size(), l) == 0) { c.i += l.size(); v->kind = Val::kOther; return true; }
    }
    return false;
}

inline bool IntField(const Val& v, int* out) {
    if (v.kind != Val::kNumber || v.num < 0 || v.num > 100000 || v.num != std::floor(v.num)) return false;
    *out = static_cast<int>(v.num);
    return true;
}

inline bool ParseEntry(Cursor& c, Preset* p, bool* valid) {
    if (!c.Eat('{')) return false;
    Val id, label, w, h;
    if (!c.Eat('}')) {
        for (;;) {
            std::string key;
            if (!ParseString(c, &key) || !c.Eat(':')) return false;
            Val v;
            if (!SkipValue(c, &v)) return false;
            if (key == "id") id = v;
            else if (key == "label") label = v;
            else if (key == "width") w = v;
            else if (key == "height") h = v;
            if (c.Eat(',')) continue;
            if (!c.Eat('}')) return false;
            break;
        }
    }
    *valid = id.kind == Val::kString && !id.str.empty() &&
             label.kind == Val::kString && !label.str.empty() &&
             IntField(w, &p->width) && IntField(h, &p->height);
    if (*valid) { p->id = id.str; p->label = label.str; }
    return true;
}

}  // namespace detail

// Returns false on malformed JSON or a missing "presets" array. Entries that
// fail the acceptance rule are dropped, not fatal.
inline bool Parse(const std::string& json, std::vector<Preset>* out) {
    out->clear();
    detail::Cursor c(json);
    if (!c.Eat('{')) return false;
    bool found = false;
    if (!c.Eat('}')) {
        for (;;) {
            std::string key;
            if (!detail::ParseString(c, &key) || !c.Eat(':')) return false;
            if (key == "presets" && !found) {
                if (!c.Eat('[')) return false;
                found = true;
                std::set<std::string> seen;
                if (!c.Eat(']')) {
                    for (;;) {
                        c.Ws();
                        Preset p;
                        bool valid = false;
                        if (c.i < json.size() && json[c.i] == '{') {
                            if (!detail::ParseEntry(c, &p, &valid)) return false;
                        } else {
                            detail::Val skip;
                            if (!detail::SkipValue(c, &skip)) return false;
                        }
                        if (valid && seen.insert(p.id).second) out->push_back(p);
                        if (c.Eat(',')) continue;
                        if (!c.Eat(']')) return false;
                        break;
                    }
                }
            } else {
                detail::Val skip;
                if (!detail::SkipValue(c, &skip)) return false;
            }
            if (c.Eat(',')) continue;
            if (!c.Eat('}')) return false;
            break;
        }
    }
    return found;
}

// The list to show. `*source` is set to "json:<path>" or "builtin (<why>)" so
// the caller can log which one was used. Never returns an empty list.
inline std::vector<Preset> Load(const std::string& path, std::string* source) {
    std::string why;
    if (path.empty()) {
        why = "no path";
    } else {
        std::ifstream f(path, std::ios::binary);
        if (!f) {
            why = "cannot open " + path;
        } else {
            std::ostringstream ss;
            ss << f.rdbuf();
            std::vector<Preset> list;
            if (!Parse(ss.str(), &list)) why = "malformed " + path;
            else if (list.empty()) why = "no valid presets in " + path;
            else { if (source) *source = "json:" + path; return list; }
        }
    }
    if (source) *source = "builtin (" + why + ")";
    return Builtin();
}

// One line per preset, "id|width|height|label": the comparison format the host
// gate uses against the launcher's Swift loader.
inline std::string Dump(const std::vector<Preset>& list) {
    std::string out;
    for (const Preset& p : list)
        out += p.id + "|" + std::to_string(p.width) + "|" + std::to_string(p.height) + "|" + p.label + "\n";
    return out;
}

}  // namespace presets
}  // namespace macapk
