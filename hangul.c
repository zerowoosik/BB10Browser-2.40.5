/* Two-beolsik composer adapted from Term49's src/hangul.c. */
#include <sys/keycodes.h>

#include "hangul.h"

static int enabled;
static int choseong = -1;
static int jungseong = -1;
static int jongseong;

static const hangul_char_t choseong_jamo[] = {
    0x3131, 0x3132, 0x3134, 0x3137, 0x3138, 0x3139, 0x3141, 0x3142, 0x3143,
    0x3145, 0x3146, 0x3147, 0x3148, 0x3149, 0x314a, 0x314b, 0x314c, 0x314d, 0x314e
};

static const hangul_char_t jungseong_jamo[] = {
    0x314f, 0x3150, 0x3151, 0x3152, 0x3153, 0x3154, 0x3155, 0x3156, 0x3157,
    0x3158, 0x3159, 0x315a, 0x315b, 0x315c, 0x315d, 0x315e, 0x315f, 0x3160,
    0x3161, 0x3162, 0x3163
};

static hangul_char_t compose_syllable(int l, int v, int t)
{
    return (hangul_char_t)(0xac00 + ((l * 21) + v) * 28 + t);
}

static int has_state(void)
{
    return choseong >= 0 || jungseong >= 0 || jongseong > 0;
}

int hangul_has_preedit(void)
{
    return has_state();
}

static void reset_state(void)
{
    choseong = -1;
    jungseong = -1;
    jongseong = 0;
}

static int emit_current(hangul_char_t *out, int out_cap)
{
    if (out_cap <= 0 || !has_state()) {
        reset_state();
        return 0;
    }
    if (choseong >= 0 && jungseong >= 0) {
        out[0] = compose_syllable(choseong, jungseong, jongseong);
    } else if (choseong >= 0) {
        out[0] = choseong_jamo[choseong];
    } else {
        out[0] = jungseong_jamo[jungseong];
    }
    reset_state();
    return 1;
}

int hangul_get_preedit(hangul_char_t *out, int out_cap)
{
    if (!out || out_cap <= 0 || !has_state()) {
        return 0;
    }
    if (choseong >= 0 && jungseong >= 0) {
        out[0] = compose_syllable(choseong, jungseong, jongseong);
    } else if (choseong >= 0) {
        out[0] = choseong_jamo[choseong];
    } else {
        out[0] = jungseong_jamo[jungseong];
    }
    return 1;
}

static int shifted_letter_to_base(int ch)
{
    if (ch >= 'A' && ch <= 'Z') {
        switch (ch) {
        case 'R': case 'E': case 'Q': case 'T': case 'W': case 'O': case 'P':
            return ch;
        default:
            return ch + ('a' - 'A');
        }
    }
    return ch;
}

static int key_to_letter(int key, int modifiers)
{
    int shifted = modifiers & (KEYMOD_SHIFT | KEYMOD_SHIFT_LOCK | KEYMOD_CAPS_LOCK);

    if (key >= 'A' && key <= 'Z' && !shifted) {
        return shifted_letter_to_base(key);
    }
    if (key >= 'A' && key <= 'Z') {
        key -= 'A' - 'a';
    }
    if (key < 'a' || key > 'z') {
        return 0;
    }
    if (shifted) {
        switch (key) {
        case 'r': case 'e': case 'q': case 't': case 'w': case 'o': case 'p':
            return key - ('a' - 'A');
        default:
            break;
        }
    }
    return key;
}

static int map_consonant(int ch, int *l, int *t)
{
    switch (ch) {
    case 'r': *l = 0;  *t = 1;  return 1;
    case 'R': *l = 1;  *t = 2;  return 1;
    case 's': *l = 2;  *t = 4;  return 1;
    case 'e': *l = 3;  *t = 7;  return 1;
    case 'E': *l = 4;  *t = 0;  return 1;
    case 'f': *l = 5;  *t = 8;  return 1;
    case 'a': *l = 6;  *t = 16; return 1;
    case 'q': *l = 7;  *t = 17; return 1;
    case 'Q': *l = 8;  *t = 0;  return 1;
    case 't': *l = 9;  *t = 19; return 1;
    case 'T': *l = 10; *t = 20; return 1;
    case 'd': *l = 11; *t = 21; return 1;
    case 'w': *l = 12; *t = 22; return 1;
    case 'W': *l = 13; *t = 0;  return 1;
    case 'c': *l = 14; *t = 23; return 1;
    case 'z': *l = 15; *t = 24; return 1;
    case 'x': *l = 16; *t = 25; return 1;
    case 'v': *l = 17; *t = 26; return 1;
    case 'g': *l = 18; *t = 27; return 1;
    default: return 0;
    }
}

static int map_vowel(int ch, int *v)
{
    switch (ch) {
    case 'k': *v = 0;  return 1;
    case 'o': *v = 1;  return 1;
    case 'i': *v = 2;  return 1;
    case 'O': *v = 3;  return 1;
    case 'j': *v = 4;  return 1;
    case 'p': *v = 5;  return 1;
    case 'u': *v = 6;  return 1;
    case 'P': *v = 7;  return 1;
    case 'h': *v = 8;  return 1;
    case 'y': *v = 12; return 1;
    case 'n': *v = 13; return 1;
    case 'b': *v = 17; return 1;
    case 'm': *v = 18; return 1;
    case 'l': *v = 20; return 1;
    default: return 0;
    }
}

static int combine_vowel(int left, int right)
{
    if (left == 8 && right == 0) return 9;
    if (left == 8 && right == 1) return 10;
    if (left == 8 && right == 20) return 11;
    if (left == 13 && right == 4) return 14;
    if (left == 13 && right == 5) return 15;
    if (left == 13 && right == 20) return 16;
    if (left == 18 && right == 20) return 19;
    return -1;
}

static int base_vowel_for_backspace(int combined)
{
    switch (combined) {
    case 9: case 10: case 11: return 8;
    case 14: case 15: case 16: return 13;
    case 19: return 18;
    default: return -1;
    }
}

static int combine_jongseong(int left, int right)
{
    if (left == 1 && right == 19) return 3;
    if (left == 4 && right == 22) return 5;
    if (left == 4 && right == 27) return 6;
    if (left == 8 && right == 1) return 9;
    if (left == 8 && right == 16) return 10;
    if (left == 8 && right == 17) return 11;
    if (left == 8 && right == 19) return 12;
    if (left == 8 && right == 25) return 13;
    if (left == 8 && right == 26) return 14;
    if (left == 8 && right == 27) return 15;
    if (left == 17 && right == 19) return 18;
    return -1;
}

static int jongseong_to_choseong(int t)
{
    switch (t) {
    case 1: return 0;
    case 2: return 1;
    case 4: return 2;
    case 7: return 3;
    case 8: return 5;
    case 16: return 6;
    case 17: return 7;
    case 19: return 9;
    case 20: return 10;
    case 21: return 11;
    case 22: return 12;
    case 23: return 14;
    case 24: return 15;
    case 25: return 16;
    case 26: return 17;
    case 27: return 18;
    default: return -1;
    }
}

static int split_jongseong(int t, int *left_t, int *right_l)
{
    switch (t) {
    case 3:  *left_t = 1;  *right_l = 9;  return 1;
    case 5:  *left_t = 4;  *right_l = 12; return 1;
    case 6:  *left_t = 4;  *right_l = 18; return 1;
    case 9:  *left_t = 8;  *right_l = 0;  return 1;
    case 10: *left_t = 8;  *right_l = 6;  return 1;
    case 11: *left_t = 8;  *right_l = 7;  return 1;
    case 12: *left_t = 8;  *right_l = 9;  return 1;
    case 13: *left_t = 8;  *right_l = 16; return 1;
    case 14: *left_t = 8;  *right_l = 17; return 1;
    case 15: *left_t = 8;  *right_l = 18; return 1;
    case 18: *left_t = 17; *right_l = 9;  return 1;
    default:
        *left_t = 0;
        *right_l = jongseong_to_choseong(t);
        return *right_l >= 0;
    }
}

void hangul_toggle(void)
{
    enabled = enabled ? 0 : 1;
    reset_state();
}

int hangul_enabled(void)
{
    return enabled;
}

int hangul_flush(hangul_char_t *out, int out_cap)
{
    return emit_current(out, out_cap);
}

int hangul_process_key(int key, int modifiers, hangul_char_t *out, int out_cap,
        int *consumed)
{
    int ch = key_to_letter(key, modifiers);
    int l = -1;
    int t = 0;
    int v = -1;
    int out_len = 0;

    *consumed = 0;

    if ((key == KEYCODE_BACKSPACE || key == 8 || key == 127 || key == 0xF008) &&
            has_state()) {
        /* Preedit-aware delete: gam -> ga -> giyeok -> empty. Compound
         * vowels/finals step back to their first component instead of
         * discarding the entire composing syllable. */
        if (jongseong > 0) {
            int left_t = 0;
            int right_l = -1;
            split_jongseong(jongseong, &left_t, &right_l);
            (void)right_l;
            jongseong = left_t;
        } else if (jungseong >= 0) {
            int base = base_vowel_for_backspace(jungseong);
            jungseong = base >= 0 ? base : -1;
        } else {
            choseong = -1;
        }
        *consumed = 1;
        return 0;
    }

    if (!ch) {
        return emit_current(out, out_cap);
    }

    if (map_vowel(ch, &v)) {
        *consumed = 1;
        if (choseong < 0 && jungseong < 0) {
            jungseong = v;
            return 0;
        }
        if (choseong < 0 && jungseong >= 0) {
            int combined = combine_vowel(jungseong, v);
            if (combined >= 0) {
                jungseong = combined;
                return 0;
            }
            out_len = emit_current(out, out_cap);
            jungseong = v;
            return out_len;
        }
        if (choseong >= 0 && jungseong < 0) {
            jungseong = v;
            return 0;
        }
        if (choseong >= 0 && jungseong >= 0 && jongseong == 0) {
            int combined = combine_vowel(jungseong, v);
            if (combined >= 0) {
                jungseong = combined;
                return 0;
            }
            out_len = emit_current(out, out_cap);
            jungseong = v;
            return out_len;
        }
        if (choseong >= 0 && jungseong >= 0 && jongseong > 0) {
            int left_t;
            int right_l;
            split_jongseong(jongseong, &left_t, &right_l);
            if (out_cap > 0) {
                out[0] = compose_syllable(choseong, jungseong, left_t);
                out_len = 1;
            }
            choseong = right_l;
            jungseong = v;
            jongseong = 0;
            return out_len;
        }
    }

    if (map_consonant(shifted_letter_to_base(ch), &l, &t)) {
        *consumed = 1;
        if (choseong < 0 && jungseong < 0) {
            choseong = l;
            return 0;
        }
        if (choseong < 0 && jungseong >= 0) {
            out_len = emit_current(out, out_cap);
            choseong = l;
            return out_len;
        }
        if (choseong >= 0 && jungseong < 0) {
            out_len = emit_current(out, out_cap);
            choseong = l;
            return out_len;
        }
        if (choseong >= 0 && jungseong >= 0 && jongseong == 0) {
            if (t > 0) {
                jongseong = t;
                return 0;
            }
            out_len = emit_current(out, out_cap);
            choseong = l;
            return out_len;
        }
        if (choseong >= 0 && jungseong >= 0 && jongseong > 0) {
            int combined = t > 0 ? combine_jongseong(jongseong, t) : -1;
            if (combined >= 0) {
                jongseong = combined;
                return 0;
            }
            out_len = emit_current(out, out_cap);
            choseong = l;
            return out_len;
        }
    }

    return emit_current(out, out_cap);
}
