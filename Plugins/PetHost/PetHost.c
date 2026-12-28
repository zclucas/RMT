/* Independent desktop pet host: layered window and named pipe. */
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <stdint.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

/* 缩放百分比来自命令行（见 parse_scale_pct），40~150 之间钳一次。 */
#define SCALE_PCT_MIN 40
#define SCALE_PCT_MAX 150
#define MAX_CMD 8
#define CMD_LEN 512
#define SAY_MAX 8
#define SAY_LEN 96
#define HIT_ALPHA 24

static int g_hide_fullscreen, g_hidden;
static int g_normal_width, g_keyboard_width;
int desk_fit(int normal, int enlarged);
#define PET_FPS 60
static int g_peripheral, g_buffer_width;
static const wchar_t *PET_CLASS = L"RMT_PetHost";
static const wchar_t *PET_POS = L"PetHost.pos";
static const wchar_t *PIPE_NAME = L"\\\\.\\pipe\\RMT_PetHost";
void desk_peripheral(void);
void desk_macro_input(WPARAM code, LPARAM value);
void desk_attention(HWND hwnd, int busy, float dt);
int desk_caption(void);
void desk_purse(void);
int desk_walk(HWND hwnd, int go_left);
int desk_walk_x(int left, int cancel);
static int g_double_press, g_click_x, g_click_y;
static UINT_PTR g_click_timer;
static HWND g_support_window;
static char g_purse_text[SAY_LEN];
static int g_purse_font;

int desk_init(const wchar_t *dir, BYTE *pixels, int size, int pad);
void desk_input(HRAWINPUT handle);
void desk_draw(float dt);
int desk_configure(const char *name);
void desk_set_working(int active);
void desk_close(void);

static CRITICAL_SECTION g_lock;
static char g_cmds[MAX_CMD][CMD_LEN];
static int g_ncmd;
static volatile int g_quit;
static volatile DWORD g_parent_pid;
static UINT_PTR g_pending_ready;
static HWND g_button_receiver;
static HWND g_hwnd;
static int g_drag, g_dx, g_dy, g_model_press;
static int g_mw, g_mh, g_vw, g_vh;
static int g_dpi = 96, g_pad_top = 56, g_fs_hide;
static int g_scale_pct = 100;
static uint8_t *g_bgra;
static char g_say_lines[SAY_MAX][SAY_LEN];
static char g_say_hint[SAY_LEN];
static char g_head_lines[SAY_MAX][SAY_LEN];
static char g_body_lines[SAY_MAX][SAY_LEN];
static int g_head_n, g_body_n, g_head_last, g_body_last;
static int g_say_n, g_say_i, g_say_hover, g_say_press, g_say_reply;
static DWORD g_say_until, g_say_hold, g_say_born;
static RECT g_say_rc;
static int g_press_x, g_press_y;
static int g_ui_alpha = 255;
static int dip(int v);

static int ieq(const char *a, const char *b) {
    if (!a || !b)
        return 0;
    while (*a && *b) {
        char ca = *a, cb = *b;
        if (ca >= 'A' && ca <= 'Z')
            ca += 32;
        if (cb >= 'A' && cb <= 'Z')
            cb += 32;
        if (ca != cb)
            return 0;
        a++;
        b++;
    }
    return *a == 0 && *b == 0;
}

static int split_lines(const char *src, char dst[][SAY_LEN], int maxn) {
    const char *p;
    int n, c = 0;
    if (!src || !src[0])
        return 0;
    p = src;
    while (*p && c < maxn) {
        n = 0;
        while (*p && *p != '|' && n + 1 < SAY_LEN)
            dst[c][n++] = *p++;
        dst[c][n] = 0;
        if (n)
            c++;
        if (*p == '|')
            p++;
    }
    return c;
}

static void tips_init(void) {
    g_head_n = split_lines("头发要乱了|摸头是奖励吗|再摸要收费了|耳朵很敏感的", g_head_lines, SAY_MAX);
    g_body_n = split_lines("不要戳那里|有话好好说|我在认真工作|嗯？干什么", g_body_lines, SAY_MAX);
    g_head_last = g_body_last = -1;
}

static void tips_set(const char *head, const char *body) {
    int n;
    n = split_lines(head, g_head_lines, SAY_MAX);
    if (n > 0)
        g_head_n = n;
    n = split_lines(body, g_body_lines, SAY_MAX);
    if (n > 0)
        g_body_n = n;
}

static int json_str(const char *j, const char *key, char *out, int cap) {
    char pat[80];
    const char *p;
    int n = 0, klen = (int)strlen(key);
    if (klen > 60)
        return 0;
    pat[0] = '"';
    memcpy(pat + 1, key, (size_t)klen);
    pat[1 + klen] = '"';
    pat[2 + klen] = 0;
    p = strstr(j, pat);
    if (!p)
        return 0;
    p = strchr(p + klen + 2, ':');
    if (!p)
        return 0;
    p++;
    while (*p == ' ' || *p == '\t')
        p++;
    if (*p != '"')
        return 0;
    p++;
    while (*p && *p != '"' && n + 1 < cap) {
        if (*p == '\\' && p[1])
            p++;
        out[n++] = *p++;
    }
    out[n] = 0;
    return n > 0;
}

static int json_num(const char *j, const char *key, float *out) {
    char pat[80];
    const char *p;
    int klen = (int)strlen(key);
    if (klen > 60)
        return 0;
    pat[0] = '"';
    memcpy(pat + 1, key, (size_t)klen);
    pat[1 + klen] = '"';
    pat[2 + klen] = 0;
    p = strstr(j, pat);
    if (!p)
        return 0;
    p = strchr(p + klen + 2, ':');
    if (!p)
        return 0;
    *out = (float)atof(p + 1);
    return 1;
}

static void say_clear(void) {
    g_say_n = 0;
    g_say_reply = 0;
    g_say_i = 0;
    g_say_until = 0;
    g_say_born = 0;
    g_say_hover = 0;
    g_say_press = 0;
    g_say_hint[0] = 0;
    g_say_rc.left = g_say_rc.top = g_say_rc.right = g_say_rc.bottom = 0;
}

static void say_arm(void) {
    g_say_until = GetTickCount() + (g_say_hold ? g_say_hold : 4500);
}

static void say_set(const char *text, const char *lines, const char *hint, float ms) {
    const char *p;
    int n;
    say_clear();
    if (!text || !text[0])
        return;
    g_say_hold = (DWORD)(ms > 800.f ? ms : 4500.f);
    if (hint && hint[0])
        lstrcpynA(g_say_hint, hint, SAY_LEN);
    p = (lines && lines[0]) ? lines : text;
    while (*p && g_say_n < SAY_MAX) {
        n = 0;
        while (*p && *p != '|' && n + 1 < SAY_LEN)
            g_say_lines[g_say_n][n++] = *p++;
        g_say_lines[g_say_n][n] = 0;
        if (n)
            g_say_n++;
        if (*p == '|')
            p++;
    }
    if (g_say_n < 1) {
        lstrcpynA(g_say_lines[0], text, SAY_LEN);
        g_say_n = 1;
    }
    g_say_i = 0;
    for (n = 0; n < g_say_n; n++) {
        if (ieq(g_say_lines[n], text)) {
            g_say_i = n;
            break;
        }
    }
    say_arm();
    g_say_born = GetTickCount();
}

static int say_hit(int x, int y) {
    if (g_say_n <= 0)
        return 0;
    return x >= g_say_rc.left && x < g_say_rc.right && y >= g_say_rc.top && y < g_say_rc.bottom;
}

static void say_pick(char lines[][SAY_LEN], int n, int *last) {
    int i;
    if (n < 1)
        return;
    i = (int)(GetTickCount() % (DWORD)n);
    if (n > 1 && i == *last)
        i = (i + 1) % n;
    *last = i;
    say_set(lines[i], NULL, NULL, 4500.f);
}

static void on_model_click(int x, int y) {
    (void)x;
    if (y - g_pad_top < g_mh * 45 / 100)
        say_pick(g_head_lines, g_head_n, &g_head_last);
    else
        say_pick(g_body_lines, g_body_n, &g_body_last);
}

static float clampf(float v, float lo, float hi) {
    if (v < lo)
        return lo;
    if (v > hi)
        return hi;
    return v;
}

static void blend_px(int x, int y, int r, int g, int b, int a) {
    size_t i;
    int sr, sg, sb, sa, dr, dg, db, da, inv, oa;
    if (x < 0 || y < 0 || x >= g_vw || y >= g_vh || a <= 0)
        return;
    a = a * g_ui_alpha / 255;
    if (a <= 0)
        return;
    if (a > 255)
        a = 255;
    i = ((size_t)y * (size_t)g_vw + (size_t)x) * 4;
    sa = a;
    sr = r * sa / 255;
    sg = g * sa / 255;
    sb = b * sa / 255;
    db = g_bgra[i + 0];
    dg = g_bgra[i + 1];
    dr = g_bgra[i + 2];
    da = g_bgra[i + 3];
    inv = 255 - sa;
    g_bgra[i + 0] = (uint8_t)(sb + db * inv / 255);
    g_bgra[i + 1] = (uint8_t)(sg + dg * inv / 255);
    g_bgra[i + 2] = (uint8_t)(sr + dr * inv / 255);
    oa = sa + da * inv / 255;
    g_bgra[i + 3] = (uint8_t)(oa > 255 ? 255 : oa);
}

static float rr_sdf(float px, float py, float x0, float y0, float x1, float y1, float rad) {
    float cx = (x0 + x1) * 0.5f;
    float cy = (y0 + y1) * 0.5f;
    float hw = (x1 - x0) * 0.5f;
    float hh = (y1 - y0) * 0.5f;
    float dx = fabsf(px - cx) - (hw - rad);
    float dy = fabsf(py - cy) - (hh - rad);
    float ox = dx > 0.f ? dx : 0.f;
    float oy = dy > 0.f ? dy : 0.f;
    float m = dx > dy ? dx : dy;
    return sqrtf(ox * ox + oy * oy) + (m < 0.f ? m : 0.f) - rad;
}

static SIZE measure_utf8(const char *utf8, int size) {
    SIZE sz = {0, 0};
    wchar_t wbuf[256];
    HDC dc;
    HFONT font, of;
    RECT rc;
    if (!utf8 || !utf8[0])
        return sz;
    if (MultiByteToWideChar(CP_UTF8, 0, utf8, -1, wbuf, 256) <= 0)
        return sz;
    dc = CreateCompatibleDC(NULL);
    if (!dc)
        return sz;
    font = CreateFontW(-size, 0, 0, 0, FW_NORMAL, 0, 0, 0, DEFAULT_CHARSET, 0, 0, CLEARTYPE_QUALITY, 0,
                       L"Microsoft YaHei UI");
    of = (HFONT)SelectObject(dc, font);
    rc.left = rc.top = rc.right = rc.bottom = 0;
    DrawTextW(dc, wbuf, -1, &rc, DT_CALCRECT | DT_SINGLELINE | DT_NOPREFIX);
    sz.cx = rc.right - rc.left;
    sz.cy = rc.bottom - rc.top;
    SelectObject(dc, of);
    DeleteObject(font);
    DeleteDC(dc);
    return sz;
}

static void draw_tail(int cx, int y0, int tw, int th) {
    int y, x, half;
    for (y = 0; y < th; y++) {
        half = (tw * (th - y)) / (2 * th);
        if (half < 1)
            half = 1;
        for (x = cx - half; x <= cx + half; x++) {
            int edge = (x == cx - half || x == cx + half || y == th - 1);
            if (edge)
                blend_px(x, y0 + y, 224, 186, 140, 150);
            else
                blend_px(x, y0 + y, 236, 217, 188, 220);
        }
    }
}

static void draw_round_chip(float x0, float y0, float x1, float y1, float rad) {
    int minx = (int)x0 - 4, miny = (int)y0 - 2, maxx = (int)x1 + 6, maxy = (int)y1 + 8;
    int x, y;
    if (rad < 2.f)
        rad = 2.f;
    for (y = miny; y < maxy; y++) {
        for (x = minx; x < maxx; x++) {
            float px = (float)x + 0.5f;
            float py = (float)y + 0.5f;
            float sdf = rr_sdf(px, py, x0, y0, x1, y1, rad);
            float sh = rr_sdf(px - 1.f, py - 3.f, x0, y0, x1, y1, rad + 0.4f);
            float shc = clampf(1.4f - sh, 0.f, 1.f);
            if (shc > 0.f && sdf > -0.2f)
                blend_px(x, y, 191, 158, 118, (int)(shc * 42.f + 0.5f));
            float fill = clampf(0.55f - sdf, 0.f, 1.f);
            if (fill > 0.f)
                blend_px(x, y, 236, 217, 188, (int)(fill * 220.f + 0.5f));
            float edge = clampf(1.15f - fabsf(sdf), 0.f, 1.f);
            if (edge > 0.f)
                blend_px(x, y, 224, 186, 140, (int)(edge * 150.f + 0.5f));
        }
    }
}

static void draw_utf8(int x, int y, int w, int h, const char *utf8, int r, int g, int b, int size) {
    wchar_t wbuf[256];
    BITMAPINFO bmi;
    void *bits = NULL;
    HDC dc;
    HBITMAP hb, old;
    HFONT font, of;
    HBRUSH br;
    RECT rc;
    uint8_t *p;
    int xx, yy;
    if (!utf8 || !utf8[0] || w < 8 || h < 8)
        return;
    if (MultiByteToWideChar(CP_UTF8, 0, utf8, -1, wbuf, 256) <= 0)
        return;
    memset(&bmi, 0, sizeof bmi);
    bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    bmi.bmiHeader.biWidth = w;
    bmi.bmiHeader.biHeight = -h;
    bmi.bmiHeader.biPlanes = 1;
    bmi.bmiHeader.biBitCount = 32;
    dc = CreateCompatibleDC(NULL);
    hb = CreateDIBSection(dc, &bmi, DIB_RGB_COLORS, &bits, NULL, 0);
    if (!dc || !hb || !bits) {
        if (hb)
            DeleteObject(hb);
        if (dc)
            DeleteDC(dc);
        return;
    }
    old = (HBITMAP)SelectObject(dc, hb);
    rc.left = rc.top = 0;
    rc.right = w;
    rc.bottom = h;
    br = CreateSolidBrush(RGB(0, 0, 0));
    FillRect(dc, &rc, br);
    DeleteObject(br);
    SetBkMode(dc, TRANSPARENT);
    SetTextColor(dc, RGB(255, 255, 255));
    font = CreateFontW(-size, 0, 0, 0, FW_NORMAL, 0, 0, 0, DEFAULT_CHARSET, 0, 0, CLEARTYPE_QUALITY, 0,
                       L"Microsoft YaHei UI");
    of = (HFONT)SelectObject(dc, font);
    DrawTextW(dc, wbuf, -1, &rc, DT_CENTER | DT_VCENTER | DT_WORDBREAK | DT_NOPREFIX | DT_END_ELLIPSIS);
    SelectObject(dc, of);
    DeleteObject(font);
    p = (uint8_t *)bits;
    for (yy = 0; yy < h; yy++) {
        for (xx = 0; xx < w; xx++) {
            uint8_t *s = p + ((size_t)yy * (size_t)w + (size_t)xx) * 4;
            int cov = s[0];
            if (s[1] > cov)
                cov = s[1];
            if (s[2] > cov)
                cov = s[2];
            if (cov < 8)
                continue;
            blend_px(x + xx, y + yy, r, g, b, cov);
        }
    }
    SelectObject(dc, old);
    DeleteObject(hb);
    DeleteDC(dc);
}

static void draw_balloon(void) {
    int bx, by, bw, bh, fade;
    DWORD now;
    if (g_say_n <= 0)
        return;
    now = GetTickCount();
    if (!g_say_hover && g_say_until && now > g_say_until) {
        say_clear();
        return;
    }
    fade = 255;
    if (g_say_born && now >= g_say_born) {
        DWORD inn = now - g_say_born;
        if (inn < 180)
            fade = (int)(inn * 255 / 180);
    }
    if (!g_say_hover && g_say_until && g_say_until - now < 750) {
        int left = (int)(g_say_until - now);
        int fo = left * 255 / 750;
        if (fo < 0)
            fo = 0;
        if (fo < fade)
            fade = fo;
    }
    g_ui_alpha = fade;
    {
        SIZE main, hint;
        int pad_x = dip(10), pad_y = dip(6), gap, tail = dip(7), fs = dip(13), hs = dip(10);
        if (g_purse_font && !lstrcmpA(g_say_lines[g_say_i], g_purse_text)) {
            fs = g_purse_font;
            pad_x = dip(4);
        }
        main = measure_utf8(g_say_lines[g_say_i], fs);
        hint.cx = hint.cy = 0;
        if (g_say_hint[0])
            hint = measure_utf8(g_say_hint, hs);
        gap = g_say_hint[0] ? dip(1) : 0;
        if (main.cx < 1)
            main.cx = dip(48);
        if (main.cy < 1)
            main.cy = dip(16);
        bw = main.cx > hint.cx ? main.cx : hint.cx;
        bw += pad_x * 2;
        if (bw < dip(64))
            bw = dip(64);
        if (bw > g_vw - dip(20))
            bw = g_vw - dip(20);
        bh = pad_y + main.cy + gap + hint.cy + pad_y;
        bx = (g_vw - bw) / 2;
        by = dip(4);
        if (by + bh + tail > g_pad_top - 2)
            by = 2;
        // 钱包对白贴近耳尖。原图耳尖离画布顶约 17%，按角色缩放留出间距。
        if (g_purse_font && !lstrcmpA(g_say_lines[g_say_i], g_purse_text))
            by = max(2, g_pad_top + g_mh * 15 / 100 - bh - tail - dip(3));
        else if (g_say_reply)
            by += min(dip(16), g_mh / 20);
        g_say_rc.left = bx;
        g_say_rc.top = by;
        g_say_rc.right = bx + bw;
        g_say_rc.bottom = by + bh + tail;
        draw_round_chip((float)bx, (float)by, (float)(bx + bw), (float)(by + bh), (float)dip(10));
        draw_tail(bx + bw / 2, by + bh - 2, dip(12), tail);
        draw_utf8(bx + pad_x, by + pad_y, bw - pad_x * 2, main.cy, g_say_lines[g_say_i], 90, 64, 48, fs);
        if (g_say_hint[0])
            draw_utf8(bx + pad_x, by + pad_y + main.cy + gap, bw - pad_x * 2, hint.cy > 0 ? hint.cy : dip(12), g_say_hint,
                      168, 132, 108, hs);
    }
    g_ui_alpha = 255;
}

static DWORD parse_parent_pid(const wchar_t *cmd) {
    DWORD pid = 0;
    if (!cmd)
        return 0;
    while (*cmd) {
        if (*cmd >= L'0' && *cmd <= L'9') {
            while (*cmd >= L'0' && *cmd <= L'9') {
                pid = pid * 10u + (DWORD)(*cmd - L'0');
                cmd++;
            }
            return pid;
        }
        cmd++;
    }
    return 0;
}

/* 缩放百分比：命令行第二段数字（"<父进程PID> <百分比>"）。缺省 100。 */
static int parse_scale_pct(const wchar_t *cmd) {
    int pct = 100, seen = 0;
    if (!cmd)
        return pct;
    while (*cmd) {
        if (*cmd >= L'0' && *cmd <= L'9') {
            int v = 0;
            while (*cmd >= L'0' && *cmd <= L'9') {
                if (v < 100000)
                    v = v * 10 + (int)(*cmd - L'0');
                cmd++;
            }
            if (seen) {
                pct = v;
                break;
            }
            seen = 1;
        } else {
            cmd++;
        }
    }
    if (pct < SCALE_PCT_MIN)
        pct = SCALE_PCT_MIN;
    if (pct > SCALE_PCT_MAX)
        pct = SCALE_PCT_MAX;
    return pct;
}

static DWORD WINAPI parent_thread(LPVOID unused) {
    HANDLE h = NULL;
    DWORD watched = 0;
    (void)unused;
    while (!g_quit) {
        DWORD pid = g_parent_pid;
        if (pid != watched) {
            if (h) {
                CloseHandle(h);
                h = NULL;
            }
            watched = pid;
            if (pid)
                h = OpenProcess(SYNCHRONIZE, FALSE, pid);
            if (pid && !h) {
                g_quit = 1;
                if (g_hwnd)
                    PostMessageW(g_hwnd, WM_CLOSE, 0, 0);
                break;
            }
        }
        if (!h) {
            Sleep(200);
            continue;
        }
        if (WaitForSingleObject(h, 250) == WAIT_OBJECT_0) {
            g_quit = 1;
            if (g_hwnd)
                PostMessageW(g_hwnd, WM_CLOSE, 0, 0);
            break;
        }
    }
    if (h)
        CloseHandle(h);
    return 0;
}

static int pipe_try_send(const char *line) {
    int i;
    for (i = 0; i < 8; i++) {
        HANDLE h = CreateFileW(PIPE_NAME, GENERIC_WRITE, 0, NULL, OPEN_EXISTING, 0, NULL);
        DWORD n = 0;
        if (h != INVALID_HANDLE_VALUE) {
            WriteFile(h, line, (DWORD)lstrlenA(line), &n, NULL);
            CloseHandle(h);
            return 1;
        }
        Sleep(50);
    }
    return 0;
}

static int handoff_existing(DWORD pid) {
    HWND exist = FindWindowW(PET_CLASS, NULL);
    char msg[96];
    int i;
    if (!exist)
        return 0;
    if (pid)
        wsprintfA(msg, "{\"cmd\":\"ping\",\"pid\":%u}\n", pid);
    else
        lstrcpyA(msg, "{\"cmd\":\"ping\"}\n");
    if (pipe_try_send(msg))
        return 1;
    PostMessageW(exist, WM_CLOSE, 0, 0);
    for (i = 0; i < 20 && IsWindow(exist); i++)
        Sleep(50);
    return FindWindowW(PET_CLASS, NULL) != NULL;
}

static void apply_cmd(const char *line) {
    char cmd[64] = {0}, name[96] = {0}, text[SAY_LEN] = {0}, lines[CMD_LEN] = {0}, hint[SAY_LEN] = {0};
    float x, y, ms;
    if (!json_str(line, "cmd", cmd, 64))
        return;
    if (ieq(cmd, "quit")) {
        g_quit = 1;
        if (g_hwnd)
            PostMessageW(g_hwnd, WM_CLOSE, 0, 0);
        return;
    }
    if (ieq(cmd, "ping")) {
        float pid = 0;
        char receiver[32];
        if (!g_peripheral && json_str(line, "buttons", receiver, sizeof receiver))
            g_button_receiver = (HWND)(UINT_PTR)_strtoui64(receiver, NULL, 10);
        if (json_num(line, "pid", &pid) && pid > 0.f)
            g_parent_pid = (DWORD)pid;
        return;
    }
    if (ieq(cmd, "purse")) {
        char window[32];
        if (!g_peripheral && json_str(line, "window", window, sizeof window))
            g_support_window = (HWND)(UINT_PTR)_strtoui64(window, NULL, 10);
        return;
    }
    if ((ieq(cmd, "visibility") || ieq(cmd, "pet")) && json_num(line, "hidden", &x))
        g_hidden = x != 0.f;
    if (ieq(cmd, "visibility"))
        return;
    if (ieq(cmd, "pet")) {
        if (json_num(line, "active", &x))
            g_hide_fullscreen = x != 0.f;
        if (g_peripheral && json_num(line, "scale", &y) && y >= SCALE_PCT_MIN && y <= SCALE_PCT_MAX) {
            g_scale_pct = (int)y;
            g_normal_width = dip(MulDiv(270, g_scale_pct, 80));
            g_keyboard_width = dip(MulDiv(405, g_scale_pct, 80));
        }
        json_str(line, "name", name, sizeof name);
        if (!g_peripheral && json_str(line, "purse", g_purse_text, sizeof g_purse_text)) {
            // 小尺寸桌宠按当前语言预先适配对白，避免每帧反复测量。
            g_purse_font = dip(13);
            while (g_purse_font > dip(9) && measure_utf8(g_purse_text, g_purse_font).cx > g_vw - dip(20) - 2 * dip(4))
                --g_purse_font;
        }
        if (desk_configure(name) && g_peripheral) {
            if (json_num(line, "working", &x))
                desk_set_working(x != 0.f);
            if (json_num(line, "ready", &x) && x > 0 && x <= 0xffffff)
                g_pending_ready = (UINT_PTR)x;
        }
        return;
    }
    if (ieq(cmd, "tips")) {
        char head[CMD_LEN] = {0}, body[CMD_LEN] = {0};
        json_str(line, "head", head, CMD_LEN);
        json_str(line, "body", body, CMD_LEN);
        tips_set(head, body);
        return;
    }
    if (ieq(cmd, "say")) {
        ms = 4500;
        json_str(line, "text", text, SAY_LEN);
        json_str(line, "lines", lines, CMD_LEN);
        json_str(line, "hint", hint, SAY_LEN);
        json_num(line, "ms", &ms);
        if (!text[0])
            say_clear();
        else {
            say_set(text, lines, hint, ms);
            g_say_reply = json_num(line, "reply", &x) && x != 0.f;
        }
        return;
    }
    if (ieq(cmd, "macro") && json_num(line, "active", &x))
        desk_set_working(x != 0.f);
}

static DWORD WINAPI pipe_thread(LPVOID unused) {
    (void)unused;
    while (!g_quit) {
        HANDLE pipe = CreateNamedPipeW(PIPE_NAME, PIPE_ACCESS_INBOUND,
                                       PIPE_TYPE_BYTE | PIPE_READMODE_BYTE | PIPE_WAIT, 1, 4096, 4096, 0, NULL);
        char buf[2048];
        DWORD n = 0;
        if (pipe == INVALID_HANDLE_VALUE) {
            Sleep(400);
            continue;
        }
        if (!ConnectNamedPipe(pipe, NULL) && GetLastError() != ERROR_PIPE_CONNECTED) {
            CloseHandle(pipe);
            continue;
        }
        while (!g_quit && ReadFile(pipe, buf, sizeof(buf) - 1, &n, NULL) && n) {
            char *line, *ctx = NULL;
            buf[n] = 0;
            line = strtok_s(buf, "\r\n", &ctx);
            while (line) {
                EnterCriticalSection(&g_lock);
                if (g_ncmd < MAX_CMD) {
                    strncpy_s(g_cmds[g_ncmd], CMD_LEN, line, _TRUNCATE);
                    g_ncmd++;
                }
                LeaveCriticalSection(&g_lock);
                line = strtok_s(NULL, "\r\n", &ctx);
            }
        }
        DisconnectNamedPipe(pipe);
        CloseHandle(pipe);
    }
    return 0;
}

static void drain_cmds(void) {
    char local[MAX_CMD][CMD_LEN];
    int n, i;
    EnterCriticalSection(&g_lock);
    n = g_ncmd;
    memcpy(local, g_cmds, sizeof(local[0]) * n);
    g_ncmd = 0;
    LeaveCriticalSection(&g_lock);
    for (i = 0; i < n; i++)
        apply_cmd(local[i]);
}

static wchar_t *exe_dir(void) {
    static wchar_t dir[MAX_PATH];
    int i, last = 0;
    GetModuleFileNameW(NULL, dir, MAX_PATH);
    for (i = 0; dir[i]; i++) {
        if (dir[i] == 0x5C)
            last = i;
    }
    dir[last] = 0;
    return dir;
}

static void path_join(wchar_t *out, const wchar_t *a, const wchar_t *b) {
    int n;
    lstrcpyW(out, a);
    n = lstrlenW(out);
    if (n && out[n - 1] != 0x5C) {
        out[n] = 0x5C;
        out[n + 1] = 0;
    }
    lstrcatW(out, b);
}

static void clamp_pos(int *x, int *y) {
    int vx = GetSystemMetrics(SM_XVIRTUALSCREEN);
    int vy = GetSystemMetrics(SM_YVIRTUALSCREEN);
    int vw = GetSystemMetrics(SM_CXVIRTUALSCREEN);
    int vh = GetSystemMetrics(SM_CYVIRTUALSCREEN);
    int m = 48;
    if (vw < 1)
        vw = GetSystemMetrics(SM_CXSCREEN);
    if (vh < 1)
        vh = GetSystemMetrics(SM_CYSCREEN);
    if (*x + g_vw < vx + m)
        *x = vx + m - g_vw;
    if (*y + g_vh < vy + m)
        *y = vy + m - g_vh;
    if (*x > vx + vw - m)
        *x = vx + vw - m;
    if (*y > vy + vh - m)
        *y = vy + vh - m;
}

static int load_pos(int *x, int *y) {
    wchar_t path[MAX_PATH];
    char buf[64] = {0};
    HANDLE f;
    DWORD n = 0;
    path_join(path, exe_dir(), PET_POS);
    if (GetFileAttributesW(path) == INVALID_FILE_ATTRIBUTES) {
        // 兼容旧宿主目录和更早的桌宠位置文件，不覆盖新目录已有的位置。
        const wchar_t *candidates[] = {
            g_peripheral ? L"..\\L2dHost\\PeripheralHost.pos" : L"..\\L2dHost\\PetHost.pos",
            L"Pet2Host.pos", L"..\\L2dHost\\Pet2Host.pos"
        };
        for (int i = 0; i < (g_peripheral ? 1 : 3); ++i) {
            wchar_t legacy[MAX_PATH];
            if (_snwprintf_s(legacy, MAX_PATH, _TRUNCATE, L"%ls\\%ls", exe_dir(), candidates[i]) < 0)
                continue;
            if (GetFileAttributesW(legacy) == INVALID_FILE_ATTRIBUTES)
                continue;
            if (!MoveFileW(legacy, path) && GetFileAttributesW(path) == INVALID_FILE_ATTRIBUTES)
                lstrcpyW(path, legacy);
            break;
        }
    }
    f = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ, NULL, OPEN_EXISTING, 0, NULL);
    if (f == INVALID_HANDLE_VALUE)
        return 0;
    if (!ReadFile(f, buf, sizeof buf - 1, &n, NULL) || n < 3) {
        CloseHandle(f);
        return 0;
    }
    CloseHandle(f);
    buf[n] = 0;
    return sscanf(buf, "%d %d", x, y) == 2;
}

static int dip(int v) {
    return (v * g_dpi + 48) / 96;
}

static void enable_dpi(void) {
    HMODULE user = GetModuleHandleW(L"user32.dll");
    HMODULE shcore;
    typedef BOOL(WINAPI * fn_ctx)(HANDLE);
    fn_ctx setctx;
    if (user) {
        setctx = (fn_ctx)GetProcAddress(user, "SetProcessDpiAwarenessContext");
        if (setctx) {
            if (setctx((HANDLE)(intptr_t)-4))
                return;
            setctx((HANDLE)(intptr_t)-3);
            return;
        }
    }
    shcore = LoadLibraryW(L"Shcore.dll");
    if (shcore) {
        typedef HRESULT(WINAPI * fn_aw)(int);
        fn_aw setaw = (fn_aw)GetProcAddress(shcore, "SetProcessDpiAwareness");
        if (setaw)
            setaw(2);
        FreeLibrary(shcore);
        return;
    }
    SetProcessDPIAware();
}

static int monitor_dpi_at(int x, int y) {
    POINT pt;
    HMONITOR mon;
    UINT dx = 96, dy = 96;
    HMODULE shcore;
    typedef HRESULT(WINAPI * fn_mon)(HMONITOR, int, UINT *, UINT *);
    fn_mon getdpi;
    HDC dc;
    int dpi;
    pt.x = x;
    pt.y = y;
    mon = MonitorFromPoint(pt, MONITOR_DEFAULTTONEAREST);
    shcore = LoadLibraryW(L"Shcore.dll");
    if (shcore) {
        getdpi = (fn_mon)GetProcAddress(shcore, "GetDpiForMonitor");
        if (getdpi && getdpi(mon, 0, &dx, &dy) >= 0 && dx >= 96) {
            FreeLibrary(shcore);
            return (int)dx;
        }
        FreeLibrary(shcore);
    }
    dc = GetDC(NULL);
    dpi = GetDeviceCaps(dc, LOGPIXELSX);
    ReleaseDC(NULL, dc);
    return dpi < 96 ? 96 : dpi;
}

static int pixel_alpha(int x, int y) {
    size_t i;
    if (!g_bgra || x < 0 || y < 0 || x >= g_vw || y >= g_vh)
        return 0;
    i = ((size_t)y * (size_t)g_vw + (size_t)x) * 4;
    return g_bgra[i + 3];
}

static int is_other_fullscreen(void) {
    HWND fg;
    RECT wr;
    MONITORINFO mi;
    wchar_t cls[64];
    static HRESULT(WINAPI * quns)(int *) = NULL;
    static int quns_tried;
    int st = 0;
    if (!quns_tried) {
        HMODULE shell = LoadLibraryW(L"shell32.dll");
        quns_tried = 1;
        if (shell)
            quns = (HRESULT(WINAPI *)(int *))GetProcAddress(shell, "SHQueryUserNotificationState");
    }
    if (quns && quns(&st) >= 0 && (st == 3 || st == 4))
        return 1;
    fg = GetForegroundWindow();
    if (!fg || fg == g_hwnd)
        return 0;
    GetClassNameW(fg, cls, 64);
    if (!lstrcmpiW(cls, L"Progman") || !lstrcmpiW(cls, L"WorkerW") || !lstrcmpiW(cls, L"Shell_TrayWnd") ||
        !lstrcmpiW(cls, PET_CLASS))
        return 0;
    GetWindowRect(fg, &wr);
    mi.cbSize = sizeof mi;
    if (!GetMonitorInfoW(MonitorFromWindow(fg, MONITOR_DEFAULTTONEAREST), &mi))
        return 0;
    if (wr.left > mi.rcMonitor.left + 4 || wr.top > mi.rcMonitor.top + 4 || wr.right < mi.rcMonitor.right - 4 ||
        wr.bottom < mi.rcMonitor.bottom - 4)
        return 0;
    return 1;
}

static void confirm_ready(HWND hwnd) {
    if (g_pending_ready && SetPropW(hwnd, L"RMT_PeripheralReady", (HANDLE)g_pending_ready))
        g_pending_ready = 0;
}

static void tick_fullscreen(HWND hwnd) {
    int hide;
    if (!hwnd || g_drag)
        return;
    hide = g_hidden || (g_hide_fullscreen && is_other_fullscreen());
    if (hide == g_fs_hide && !(g_pending_ready && !hide && !IsWindowVisible(hwnd)))
        return;
    g_fs_hide = hide;
    ShowWindow(hwnd, hide ? SW_HIDE : SW_SHOWNOACTIVATE);
}

static void save_pos(HWND hwnd) {
    wchar_t path[MAX_PATH];
    char line[64];
    RECT rc;
    HANDLE f;
    DWORD n = 0;
    if (!hwnd)
        return;
    GetWindowRect(hwnd, &rc);
    path_join(path, exe_dir(), PET_POS);
    // 位置文件始终使用常规尺寸的左上角，切换键鼠后仍以右下角对齐。
    rc.left = rc.right - g_normal_width;
    rc.top = rc.bottom - g_normal_width - g_pad_top;
    wsprintfA(line, "%d %d\n", rc.left, rc.top);
    f = CreateFileW(path, GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
    if (f == INVALID_HANDLE_VALUE)
        return;
    WriteFile(f, line, (DWORD)lstrlenA(line), &n, NULL);
    CloseHandle(f);
}

static int load_runtime(void) {
    tips_init();
    g_pad_top = max(40, dip(56));
    int scale_base = 80;
    if (!g_peripheral)
        scale_base = 100;
    g_vw = g_mw = g_mh = dip(MulDiv(270, g_scale_pct, scale_base));
    g_vh = g_mh + g_pad_top;
    g_normal_width = g_vw;
    g_keyboard_width = dip(MulDiv(405, g_scale_pct, 80));
    g_buffer_width = g_peripheral ? dip(MulDiv(405, SCALE_PCT_MAX, 80)) : g_normal_width;
    g_bgra = (uint8_t *)calloc((size_t)g_buffer_width * (g_buffer_width + g_pad_top), 4);
    return g_bgra && desk_init(exe_dir(), g_bgra, g_mw, g_pad_top);
}

static LRESULT CALLBACK wndproc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
    int x = (int)(short)LOWORD(lp);
    int y = (int)(short)HIWORD(lp);
    if (msg == WM_APP + 0x2B3 && g_peripheral) {
        desk_macro_input(wp, lp);
        return 0;
    }
    // Keep release events while the peripheral overlay is temporarily hidden.
    if (msg == WM_INPUT && g_peripheral)
        desk_input((HRAWINPUT)lp);
    if (msg == WM_NCHITTEST) {
        POINT pt;
        pt.x = x;
        pt.y = y;
        ScreenToClient(hwnd, &pt);
        if (g_drag)
            return HTCLIENT;
        if (say_hit(pt.x, pt.y))
            return HTCLIENT;
        if (pixel_alpha(pt.x, pt.y) < HIT_ALPHA)
            return HTTRANSPARENT;
        return HTCLIENT;
    }
    if (msg == WM_TIMER && g_click_timer && wp == g_click_timer) {
        KillTimer(hwnd, g_click_timer);
        g_click_timer = 0;
        if (!g_fs_hide && !g_drag)
            on_model_click(g_click_x, g_click_y);
        return 0;
    }
    if (msg == WM_LBUTTONDBLCLK) {
        if (g_click_timer) {
            KillTimer(hwnd, g_click_timer);
            g_click_timer = 0;
            g_double_press = 1;
        }
        msg = WM_LBUTTONDOWN;
    }
    if (msg == WM_LBUTTONDOWN) {
        POINT pt;
        RECT rc;
        g_press_x = x;
        g_press_y = y;
        g_drag = 0;
        g_say_press = say_hit(x, y);
        g_model_press = !g_say_press;
        SetCapture(hwnd);
        GetCursorPos(&pt);
        GetWindowRect(hwnd, &rc);
        g_dx = pt.x - rc.left;
        g_dy = pt.y - rc.top;
        return 0;
    }
    if (msg == WM_MOUSEMOVE) {
        if (!g_drag && (g_say_press || g_model_press)) {
            int dx = x - g_press_x, dy = y - g_press_y;
            if (dx * dx + dy * dy > 64) {
                POINT pt;
                RECT rc;
                g_drag = 1;
                desk_walk_x(0, 1);
                GetCursorPos(&pt);
                GetWindowRect(hwnd, &rc);
                g_dx = pt.x - rc.left;
                g_dy = pt.y - rc.top;
            }
        }
        if (g_drag) {
            POINT pt;
            GetCursorPos(&pt);
            SetWindowPos(hwnd, NULL, pt.x - g_dx, pt.y - g_dy, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
            return 0;
        }
        g_say_hover = say_hit(x, y);
        if (g_say_n > 0) {
            TRACKMOUSEEVENT tme;
            tme.cbSize = sizeof tme;
            tme.dwFlags = TME_LEAVE;
            tme.hwndTrack = hwnd;
            tme.dwHoverTime = 0;
            TrackMouseEvent(&tme);
        }
        return 0;
    }
    if (msg == WM_MOUSELEAVE) {
        g_say_hover = 0;
        if (g_say_n > 0)
            say_arm();
        return 0;
    }
    if (msg == WM_LBUTTONUP) {
        int dragged = g_drag;
        if (!g_drag) {
            if (g_say_press && say_hit(x, y))
                say_clear();
            else if (g_model_press)
                {
                    if (!g_peripheral && g_double_press) {
                        if (!desk_walk(hwnd, x < g_mw / 2))
                            on_model_click(x, y);
                    } else if (!g_peripheral) {
                        g_click_x = x;
                        g_click_y = y;
                        g_click_timer = SetTimer(hwnd, 1, GetDoubleClickTime(), NULL);
                        if (!g_click_timer)
                            on_model_click(x, y);
                    }
                }
        }
        g_double_press = 0;
        g_say_press = 0;
        g_model_press = 0;
        g_drag = 0;
        ReleaseCapture();
        if (dragged)
            save_pos(hwnd);
        return 0;
    }
    if (msg == WM_RBUTTONUP) {
        if (say_hit(x, y))
            say_clear();
        else if (!g_peripheral && pixel_alpha(x, y) >= HIT_ALPHA) {
            HWND receiver = g_button_receiver;
            DWORD pid = 0;
            if (receiver && GetWindowThreadProcessId(receiver, &pid) && pid == g_parent_pid)
                PostMessageW(receiver, WM_APP + 0x2B2, (WPARAM)hwnd, g_say_n > 0);
        }
        return 0;
    }
    if (msg == WM_DESTROY) {
        RemovePropW(hwnd, L"RMT_PeripheralReady");
        save_pos(hwnd);
        g_quit = 1;
        PostQuitMessage(0);
        return 0;
    }
    return DefWindowProcW(hwnd, msg, wp, lp);
}

int WINAPI wWinMain(HINSTANCE inst, HINSTANCE prev, PWSTR cmd, int show) {
    WNDCLASSW wc;
    RECT work;
    HWND hwnd;
    HDC screen, mem;
    BITMAPINFO bmi;
    void *bits = NULL;
    HBITMAP hbmp, old;
    BLENDFUNCTION blend;
    SIZE size;
    POINT src_pt, dst;
    MSG msg;
    LARGE_INTEGER freq, last, now;
    HANDLE frame_timer;
    (void)prev;
    (void)show;
    enable_dpi();
    g_parent_pid = parse_parent_pid(cmd);
    g_scale_pct = parse_scale_pct(cmd);
    if (cmd && wcsstr(cmd, L"--peripheral")) {
        g_peripheral = 1;
        PET_CLASS = L"RMT_PeripheralHost";
        PET_POS = L"PeripheralHost.pos";
        PIPE_NAME = L"\\\\.\\pipe\\RMT_PeripheralHost";
        desk_peripheral();
    }
    if (handoff_existing(g_parent_pid))
        return 0;
    InitializeCriticalSection(&g_lock);
    {
        RECT wr;
        int wx, wy;
        SystemParametersInfoW(SPI_GETWORKAREA, 0, &wr, 0);
        wx = wr.right - 240;
        wy = wr.bottom - 240;
        load_pos(&wx, &wy);
        g_dpi = monitor_dpi_at(wx, wy);
    }
    if (!load_runtime())
        return 1;
    CreateThread(NULL, 0, parent_thread, NULL, 0, NULL);
    CreateThread(NULL, 0, pipe_thread, NULL, 0, NULL);

    memset(&wc, 0, sizeof wc);
    if (!g_peripheral)
        wc.style = CS_DBLCLKS;
    wc.lpfnWndProc = wndproc;
    wc.hInstance = inst;
    wc.hCursor = LoadCursorW(NULL, IDC_ARROW);
    wc.lpszClassName = PET_CLASS;
    RegisterClassW(&wc);
    SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0);
    {
        int wx = work.right - g_vw - 24, wy = work.bottom - g_vh - 24;
        if (load_pos(&wx, &wy))
            clamp_pos(&wx, &wy);
        else {
            RECT other;
            HWND first = FindWindowW(g_peripheral ? L"RMT_PetHost" : L"RMT_PeripheralHost", NULL);
            if (first && GetWindowRect(first, &other)) {
                wx = other.left - g_vw - dip(12);
                if (wx < work.left)
                    wx = other.right + dip(12);
                wy = other.bottom - g_vh;
            }
            clamp_pos(&wx, &wy);
        }
        hwnd = CreateWindowExW(WS_EX_LAYERED | WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE, wc.lpszClassName,
                               L"RMT Pet Host", WS_POPUP, wx, wy, g_vw, g_vh, NULL, NULL, inst, NULL);
    }
    if (!hwnd)
        return 1;
    g_hwnd = hwnd;
    RAWINPUTDEVICE devices[] = {{1, 6, RIDEV_INPUTSINK, hwnd}, {1, 2, RIDEV_INPUTSINK, hwnd}};
    RegisterRawInputDevices(devices, 2, sizeof(RAWINPUTDEVICE));
    ShowWindow(hwnd, SW_SHOWNOACTIVATE);

    screen = GetDC(NULL);
    mem = CreateCompatibleDC(screen);
    memset(&bmi, 0, sizeof bmi);
    bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    bmi.bmiHeader.biWidth = g_buffer_width;
    bmi.bmiHeader.biHeight = -(g_buffer_width + g_pad_top);
    bmi.bmiHeader.biPlanes = 1;
    bmi.bmiHeader.biBitCount = 32;
    hbmp = CreateDIBSection(mem, &bmi, DIB_RGB_COLORS, &bits, NULL, 0);
    old = (HBITMAP)SelectObject(mem, hbmp);
    blend.BlendOp = AC_SRC_OVER;
    blend.BlendFlags = 0;
    blend.SourceConstantAlpha = 255;
    blend.AlphaFormat = AC_SRC_ALPHA;
    size.cx = g_vw;
    size.cy = g_vh;
    src_pt.x = src_pt.y = 0;
    // 等到下一帧的截止时间，期间仍响应窗口消息。旧系统保留原等待方式。
    frame_timer = CreateWaitableTimerExW(NULL, NULL, CREATE_WAITABLE_TIMER_HIGH_RESOLUTION,
                                         TIMER_MODIFY_STATE | SYNCHRONIZE);
    QueryPerformanceFrequency(&freq);
    QueryPerformanceCounter(&last);

    while (!g_quit) {
        while (PeekMessageW(&msg, NULL, 0, 0, PM_REMOVE)) {
            if (msg.message == WM_QUIT) {
                g_quit = 1;
                break;
            }
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
        QueryPerformanceCounter(&now);
        if ((now.QuadPart - last.QuadPart) * PET_FPS >= freq.QuadPart) {
            float dt = (float)(now.QuadPart - last.QuadPart) / (float)freq.QuadPart;
            RECT rc;
            last = now;
            if (dt > 0.1f)
                dt = 0.1f;
            drain_cmds();
            tick_fullscreen(hwnd);
            if (g_fs_hide) {
                if (g_hidden && !IsWindowVisible(hwnd))
                    confirm_ready(hwnd);
                g_support_window = NULL;
                desk_walk_x(0, 1);
                Sleep(50);
                continue;
            }
            g_vw = g_mw = g_mh = desk_fit(g_normal_width, g_keyboard_width);
            g_vh = g_vw + g_pad_top;
            int notify_purse = 0;
            if (!g_peripheral) {
                desk_attention(hwnd, g_say_n || g_drag || g_model_press, dt);
                if (g_support_window && g_support_window == GetForegroundWindow() && g_purse_text[0])
                    desk_purse();
                g_support_window = NULL;
            }
            desk_draw(dt);
            if (!g_peripheral) {
                int hold = desk_caption();
                notify_purse = hold != 0;
                if (hold > 0 && g_purse_text[0] && !g_say_n)
                    say_set(g_purse_text, NULL, NULL, (float)hold);
            }
            draw_balloon();
            if (bits) {
                int stride = bmi.bmiHeader.biWidth;
                if (stride == g_vw)
                    memcpy(bits, g_bgra, (size_t)g_vw * g_vh * 4);
                else
                    for (int row = 0; row < g_vh; ++row)
                        memcpy((BYTE *)bits + row * stride * 4, g_bgra + row * g_vw * 4, g_vw * 4);
            }
            GetWindowRect(hwnd, &rc);
            dst.x = rc.left;
            dst.y = rc.top;
            dst.x = desk_walk_x(dst.x, g_drag);
            if (size.cx != g_vw) {
                dst.x = rc.right - g_vw;
                dst.y = rc.bottom - g_vh;
                size.cx = g_vw;
                size.cy = g_vh;
                HMONITOR monitor = MonitorFromRect(&rc, MONITOR_DEFAULTTONEAREST);
                MONITORINFO mi = { sizeof mi };
                if (GetMonitorInfoW(monitor, &mi)) {
                    dst.x = max(mi.rcWork.left, min(dst.x, mi.rcWork.right - g_vw));
                    dst.y = min(mi.rcWork.bottom - g_vh, max(mi.rcWork.top - g_pad_top, dst.y));
                }
            }
            BOOL presented = UpdateLayeredWindow(hwnd, screen, &dst, &size, mem, &src_pt, 0, &blend, ULW_ALPHA);
            if (g_pending_ready && presented && IsWindowVisible(hwnd))
                confirm_ready(hwnd);
            if (notify_purse && presented && IsWindowVisible(hwnd)) {
                DWORD pid = 0;
                if (g_button_receiver && GetWindowThreadProcessId(g_button_receiver, &pid) && pid == g_parent_pid)
                    PostMessageW(g_button_receiver, WM_APP + 0x2B3, (WPARAM)hwnd, 0);
            }
        } else {
            LARGE_INTEGER due;
            LONGLONG remaining = (freq.QuadPart + PET_FPS - 1) / PET_FPS - (now.QuadPart - last.QuadPart);
            due.QuadPart = -((remaining * 10000000 + freq.QuadPart - 1) / freq.QuadPart);
            if (frame_timer && SetWaitableTimer(frame_timer, &due, 0, NULL, NULL, FALSE))
                MsgWaitForMultipleObjectsEx(1, &frame_timer, 40, QS_ALLINPUT, MWMO_INPUTAVAILABLE);
            else
                Sleep(8);
        }
    }

    if (frame_timer)
        CloseHandle(frame_timer);
    SelectObject(mem, old);
    DeleteObject(hbmp);
    DeleteDC(mem);
    ReleaseDC(NULL, screen);
    desk_close();
    free(g_bgra);
    DeleteCriticalSection(&g_lock);
    return 0;
}
