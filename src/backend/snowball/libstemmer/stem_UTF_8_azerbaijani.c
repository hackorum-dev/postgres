/* Generated from azerbaijani.sbl by Snowball 3.2.1 - https://snowballstem.org/ */

#include "stem_UTF_8_azerbaijani.h"

#include <stddef.h>

#include "snowball_runtime.h"

#ifdef SNOWBALL_BIGENDIAN
#define S(W) ((0x##W & 0xff) << 8 | 0x##W >> 8)
#else
#define S(W) (0x##W)
#endif

#ifdef __cplusplus
extern "C" {
#endif
extern int azerbaijani_UTF_8_stem(struct SN_env * z);
#ifdef __cplusplus
}
#endif

static int r_n_buffer(struct SN_env * z);
static int r_I(struct SN_env * z);
static int r_A(struct SN_env * z);

#define s_4 (s_6 + 1)
static const symbol s_0[] = { 'y', 'a' };
static const symbol s_1[] = { 0xC4, 0xB1 };
static const symbol s_2[] = { 'i' };
static const symbol s_3[] = { 0xCC, 0x87 };
static const symbol s_9[] = { 'k' };
static const symbol s_5[] = { 'd', 0xC9, 0x99 };
static const symbol s_6[] = { 'n', 'd', 'a' };
static const symbol s_7[] = { 0xC5, 0x9F, 0xC3, 0xBC, 'n', 'a' };
static const symbol s_8[] = { 'q' };

static const unsigned short a_0[] = {
    0x0000 , 0x7174 , 0x0004 , 0x000B , 0x0000 , 0x0007 , 0xC001 , S(7261),
    S(6261), S(C461), S(009F), 0x0000 , 0x0008 , 0xC001 , S(BCC3), S(6B72),
    S(7969), S(99C9)
};

static const unsigned short a_1[] = {
    0x0000 , 0x6199 , 0xFFFF , 0x0004 , 0x0000 , 0xC9C9 , 0xFFFE
};

static const unsigned short a_2[] = {
    0x0000 , 0xBC69 , 0xFFFE , 0x0000 , 0x0000 , 0x0000 , 0x0000 , 0x0000 ,
    0x0000 , 0x0000 , 0x0000 , 0x0000 , 0x0000 , 0x0000 , 0xFFFD , 0x0000 ,
    0x0000 , 0x0000 , 0x0000 , 0x0000 , 0x0000 , 0x0000 , 0x0000 , 0x0000 ,
    0x0000 , 0x0000 , 0x0000 , 0x0000 , 0x0000 , 0x0000 , 0x0000 , 0x0000 ,
    0x0000 , 0x0000 , 0x0000 , 0x0000 , 0x0000 , 0x0000 , 0x0000 , 0x0000 ,
    0x0000 , 0x0000 , 0x0000 , 0x0000 , 0x0000 , 0x0000 , 0x0000 , 0x0000 ,
    0x0000 , 0x0000 , 0x0000 , 0x0000 , 0x0000 , 0x0000 , 0x0000 , 0x0000 ,
    0x0000 , 0x0000 , 0x0000 , 0x0000 , 0x0000 , 0x0000 , 0x0000 , 0x0000 ,
    0x0000 , 0x0000 , 0x0000 , 0x0000 , 0x0000 , 0x0000 , 0x0000 , 0x0000 ,
    0x0000 , 0x0000 , 0x0056 , 0x0000 , 0x0000 , 0x0000 , 0x0000 , 0x0000 ,
    0x0000 , 0x0000 , 0x0000 , 0x0000 , 0x0000 , 0x0059 , 0x0000 , 0xC4C4 ,
    0xFFFF , 0x0000 , 0xC3C3 , 0xFFFC
};

static const unsigned short a_3[] = {
    0x0000 , 0x69B1 , 0x0004 , 0x0007 , 0x0000 , 0x6B6B , 0xFFFE , 0x0000 ,
    0x0002 , 0xFFFF , S(C46B)
};

static const unsigned short a_4[] = {
    0x0000 , 0x799F , 0xFFFE , 0x0004 , 0x0000 , 0xC4C4 , 0xFFFF
};

static const unsigned char g_vowel[] = { 17, 65, 16, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 32, 8, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1 };

static const unsigned char g_back_vowel[] = { 1, 64, 16, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1 };

static const unsigned char g_front_vowel[] = { 17, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 130, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 16 };

static const unsigned char g_ai_vowel[] = { 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1 };

static const unsigned char g_ei_vowel[] = { 17, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 16 };

static const unsigned char g_ou_vowel[] = { 65 };

static const unsigned char g_round_front_vowel[] = { 65 };

static const unsigned char g_n_buffer_vowel[] = { 17, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 130, 0, 0, 0, 0, 0, 0, 16, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 16 };

static const unsigned char g_soft_vowel[] = { 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 8, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1 };

static int r_n_buffer(struct SN_env * z) {
    (void)z;
    do {
        if (in_grouping_b_U(z, g_n_buffer_vowel, 101, 601, 0)) goto lab0;
        break;
    lab0:
        if (!(eq_s_b(z, 2, s_0))) return 0;
    } while (0);
    return 1;
}

static int r_A(struct SN_env * z) {
    int among_var;
    if (z->c <= z->lb || (z->p[z->c - 1] != 97 && z->p[z->c - 1] != 153)) return 0;
    among_var = find_among_b(z, a_1);
    if (!among_var) return 0;
    switch (among_var) {
        case 1:
            {
                int v_1 = z->l - z->c;
                if (out_grouping_b_U(z, g_vowel, 97, 601, 1) < 0) return 0;
                if (in_grouping_b_U(z, g_back_vowel, 97, 305, 0)) return 0;
                z->c = z->l - v_1;
            }
            break;
        case 2:
            {
                int v_2 = z->l - z->c;
                if (out_grouping_b_U(z, g_vowel, 97, 601, 1) < 0) return 0;
                if (in_grouping_b_U(z, g_front_vowel, 101, 601, 0)) return 0;
                z->c = z->l - v_2;
            }
            break;
    }
    return 1;
}

static int r_I(struct SN_env * z) {
    int among_var;
    among_var = find_among_b(z, a_2);
    if (!among_var) return 0;
    switch (among_var) {
        case 1:
            {
                int v_1 = z->l - z->c;
                if (out_grouping_b_U(z, g_vowel, 97, 601, 1) < 0) return 0;
                if (in_grouping_b_U(z, g_ai_vowel, 97, 305, 0)) return 0;
                z->c = z->l - v_1;
            }
            break;
        case 2:
            {
                int v_2 = z->l - z->c;
                if (out_grouping_b_U(z, g_vowel, 97, 601, 1) < 0) return 0;
                if (in_grouping_b_U(z, g_ei_vowel, 101, 601, 0)) return 0;
                z->c = z->l - v_2;
            }
            break;
        case 3:
            {
                int v_3 = z->l - z->c;
                if (out_grouping_b_U(z, g_vowel, 97, 601, 1) < 0) return 0;
                if (in_grouping_b_U(z, g_ou_vowel, 111, 117, 0)) return 0;
                z->c = z->l - v_3;
            }
            break;
        case 4:
            {
                int v_4 = z->l - z->c;
                if (out_grouping_b_U(z, g_vowel, 97, 601, 1) < 0) return 0;
                if (in_grouping_b_U(z, g_round_front_vowel, 246, 252, 0)) return 0;
                z->c = z->l - v_4;
            }
            break;
    }
    return 1;
}

extern int azerbaijani_UTF_8_stem(struct SN_env * z) {
    int among_var;
    int b_vowel_ending;
    int i_protect;
    int i_p4;
    int i_p3;
    int i_p2;
    {
        int v_1 = z->c;
        z->bra = z->c;
        if (!(eq_s(z, 2, s_1))) goto lab1;
        z->ket = z->c;
        {
            int ret = slice_from_s(z, 1, s_2);
            if (ret < 0) return ret;
        }
    lab1:
        z->c = v_1;
    }
    {
        int v_2 = z->c;
        while (1) {
            int v_3 = z->c;
            while (1) {
                if (z->c == z->l || z->p[z->c] != 'i') goto lab4;
                z->c++;
                break;
            lab4:
                {
                    int ret = skip_utf8(z->p, z->c, z->l, 1);
                    if (ret < 0) goto lab3;
                    z->c = ret;
                }
            }
            {
                int v_4 = z->c;
                z->bra = z->c;
                {
                    int v_5 = 1;
                    while (1) {
                        if (!(eq_s(z, 2, s_3))) goto lab6;
                        v_5--;
                        continue;
                    lab6:
                        break;
                    }
                    if (v_5 > 0) { z->c = v_4; goto lab5; }
                }
                z->ket = z->c;
                {
                    int ret = slice_del(z);
                    if (ret < 0) return ret;
                }
            lab5:
                ;
            }
            continue;
        lab3:
            z->c = v_3;
            break;
        }
        z->c = v_2;
    }
    b_vowel_ending = 0;
    {
        int v_6 = z->c;
        {
            int i; for (i = 2; i > 0; i--) {
                {
                    int ret = out_grouping_U(z, g_vowel, 97, 601, 1);
                    if (ret < 0) return 0;
                    z->c += ret;
                }
            }
        }
        z->c = v_6;
    }
    i_p2 = z->l;
    i_p3 = z->l;
    i_p4 = z->l;
    {
        int v_7 = z->c;
        {
            int ret = skip_utf8(z->p, z->c, z->l, 2);
            if (ret < 0) goto lab8;
            z->c = ret;
        }
        i_p2 = z->c;
        {
            int ret = skip_utf8(z->p, z->c, z->l, 1);
            if (ret < 0) goto lab8;
            z->c = ret;
        }
        i_p3 = z->c;
        {
            int ret = skip_utf8(z->p, z->c, z->l, 1);
            if (ret < 0) goto lab8;
            z->c = ret;
        }
        i_p4 = z->c;
    lab8:
        z->c = v_7;
    }
    i_protect = 0;
    {
        int v_8 = z->c;
        if (z->c + 7 >= z->l || (z->p[z->c + 7] != 159 && z->p[z->c + 7] != 201)) goto lab9;
        if (!find_among(z, a_0)) goto lab9;
        i_protect = z->c;
        if (i_p2 >= i_protect) goto lab9;
        i_p2 = i_protect;
        if (i_p3 >= i_protect) goto lab9;
        i_p3 = i_protect;
        if (i_p4 >= i_protect) goto lab9;
        i_p4 = i_protect;
    lab9:
        z->c = v_8;
    }
    z->lb = z->c; z->c = z->l;
    {
        int v_9 = z->l - z->c;
        z->ket = z->c;
        if (z->c <= z->lb || z->p[z->c - 1] != 'r') goto lab11;
        z->c--;
        if (!r_I(z)) goto lab11;
        if (z->c <= z->lb || z->p[z->c - 1] != 'd') goto lab11;
        z->c--;
        if (i_p2 > z->c) goto lab11;
        z->bra = z->c;
        {
            int ret = slice_del(z);
            if (ret < 0) return ret;
        }
        b_vowel_ending = 0;
    lab11:
        z->c = z->l - v_9;
    }
    {
        int v_10 = z->l - z->c;
        z->ket = z->c;
        if (z->c - 1 <= z->lb || (z->p[z->c - 1] != 105 && z->p[z->c - 1] != 177)) goto lab12;
        among_var = find_among_b(z, a_3);
        if (!among_var) goto lab12;
        switch (among_var) {
            case 1:
                {
                    int v_11 = z->l - z->c;
                    if (!(eq_s_b(z, 2, s_4))) goto lab12;
                    z->c = z->l - v_11;
                }
                break;
            case 2:
                {
                    int v_12 = z->l - z->c;
                    if (!(eq_s_b(z, 3, s_5))) goto lab12;
                    z->c = z->l - v_12;
                }
                break;
        }
        z->bra = z->c;
        {
            int ret = slice_del(z);
            if (ret < 0) return ret;
        }
        b_vowel_ending = 0;
    lab12:
        z->c = z->l - v_10;
    }
    {
        int v_13 = z->l - z->c;
        do {
            int v_14 = z->l - z->c;
            z->ket = z->c;
            do {
                int v_15 = z->l - z->c;
                if (z->c <= z->lb || z->p[z->c - 1] != 'n') goto lab15;
                z->c--;
                do {
                    int v_16 = z->l - z->c;
                    if (!r_A(z)) goto lab16;
                    if (!(eq_s_b(z, 2, s_6))) goto lab16;
                    break;
                lab16:
                    z->c = z->l - v_16;
                    if (!r_I(z)) goto lab15;
                    if (z->c <= z->lb || z->p[z->c - 1] != 'n') goto lab15;
                    z->c--;
                } while (0);
                break;
            lab15:
                z->c = z->l - v_15;
                if (!r_A(z)) goto lab17;
                do {
                    if (!(eq_s_b(z, 2, s_6))) goto lab18;
                    break;
                lab18:
                    if (z->c <= z->lb || z->p[z->c - 1] != 'n') goto lab17;
                    z->c--;
                } while (0);
                break;
            lab17:
                z->c = z->l - v_15;
                if (!r_I(z)) goto lab14;
                if (z->c <= z->lb || z->p[z->c - 1] != 'n') goto lab14;
                z->c--;
            } while (0);
            z->bra = z->c;
            {
                int v_17 = z->l - z->c;
                if (!r_I(z)) goto lab14;
                do {
                    int v_18 = z->l - z->c;
                    if (z->c <= z->lb || z->p[z->c - 1] != 'r') goto lab19;
                    z->c--;
                    if (!r_A(z)) goto lab19;
                    if (z->c <= z->lb || z->p[z->c - 1] != 'l') goto lab19;
                    z->c--;
                    break;
                lab19:
                    z->c = z->l - v_18;
                    if (out_grouping_b_U(z, g_vowel, 97, 601, 0)) goto lab14;
                } while (0);
                z->c = z->l - v_17;
            }
            {
                int ret = slice_del(z);
                if (ret < 0) return ret;
            }
            b_vowel_ending = 0;
            break;
        lab14:
            z->c = z->l - v_14;
            z->ket = z->c;
            do {
                int v_19 = z->l - z->c;
                if (z->c <= z->lb || z->p[z->c - 1] != 'n') goto lab21;
                z->c--;
                if (!r_A(z)) goto lab21;
                if (z->c <= z->lb || z->p[z->c - 1] != 'd') goto lab21;
                z->c--;
                if (i_p2 > z->c) goto lab21;
                break;
            lab21:
                z->c = z->l - v_19;
                if (!r_A(z)) goto lab22;
                if (z->c <= z->lb || z->p[z->c - 1] != 'd') goto lab22;
                z->c--;
                if (i_p2 > z->c) goto lab22;
                break;
            lab22:
                z->c = z->l - v_19;
                if (!r_A(z)) goto lab23;
                if (z->c <= z->lb || z->p[z->c - 1] != 'l') goto lab23;
                z->c--;
                do {
                    int v_20 = z->l - z->c;
                    if (z->c <= z->lb || z->p[z->c - 1] != 'y') goto lab24;
                    z->c--;
                    {
                        int v_21 = z->l - z->c;
                        if (in_grouping_b_U(z, g_vowel, 97, 601, 0)) goto lab24;
                        z->c = z->l - v_21;
                    }
                    if (i_p4 > z->c) goto lab24;
                    break;
                lab24:
                    z->c = z->l - v_20;
                    {
                        int v_22 = z->l - z->c;
                        if (out_grouping_b_U(z, g_vowel, 97, 601, 0)) goto lab23;
                        z->c = z->l - v_22;
                    }
                    if (i_p4 > z->c) goto lab23;
                } while (0);
                break;
            lab23:
                z->c = z->l - v_19;
                if (z->c <= z->lb || z->p[z->c - 1] != 'n') goto lab25;
                z->c--;
                if (!r_I(z)) goto lab25;
                if (z->c <= z->lb || z->p[z->c - 1] != 'n') goto lab25;
                z->c--;
                {
                    int v_23 = z->l - z->c;
                    if (!r_n_buffer(z)) goto lab25;
                    z->c = z->l - v_23;
                }
                if (i_p4 > z->c) goto lab25;
                break;
            lab25:
                z->c = z->l - v_19;
                if (!r_A(z)) goto lab26;
                if (z->c <= z->lb || z->p[z->c - 1] != 'y') goto lab26;
                z->c--;
                {
                    int v_24 = z->l - z->c;
                    if (in_grouping_b_U(z, g_vowel, 97, 601, 0)) goto lab26;
                    z->c = z->l - v_24;
                }
                if (i_p3 > z->c) goto lab26;
                break;
            lab26:
                z->c = z->l - v_19;
                if (!r_I(z)) goto lab20;
                if (z->c <= z->lb || z->p[z->c - 1] != 'n') goto lab20;
                z->c--;
                {
                    int v_25 = z->l - z->c;
                    if (!r_n_buffer(z)) goto lab20;
                    z->c = z->l - v_25;
                }
                if (i_p4 > z->c) goto lab20;
            } while (0);
            z->bra = z->c;
            {
                int ret = slice_del(z);
                if (ret < 0) return ret;
            }
            b_vowel_ending = 0;
            break;
        lab20:
            z->c = z->l - v_14;
            z->ket = z->c;
            do {
                int v_26 = z->l - z->c;
                if (z->c <= z->lb || z->p[z->c - 1] != 'n') goto lab27;
                z->c--;
                if (!r_I(z)) goto lab27;
                {
                    int v_27 = z->l - z->c;
                    if (out_grouping_b_U(z, g_vowel, 97, 601, 0)) goto lab27;
                    z->c = z->l - v_27;
                }
                if (i_p4 > z->c) goto lab27;
                break;
            lab27:
                z->c = z->l - v_26;
                if (!r_A(z)) goto lab13;
                {
                    int v_28 = z->l - z->c;
                    if (out_grouping_b_U(z, g_vowel, 97, 601, 0)) goto lab13;
                    z->c = z->l - v_28;
                }
                if (i_p3 > z->c) goto lab13;
            } while (0);
            z->bra = z->c;
            {
                int ret = slice_del(z);
                if (ret < 0) return ret;
            }
            b_vowel_ending = 1;
        } while (0);
    lab13:
        z->c = z->l - v_13;
    }
    {
        int v_29 = z->l - z->c;
        do {
            int v_30 = z->l - z->c;
            z->ket = z->c;
            do {
                int v_31 = z->l - z->c;
                if (!r_I(z)) goto lab30;
                if (z->c <= z->lb || z->p[z->c - 1] != 'r') goto lab30;
                z->c--;
                if (!r_A(z)) goto lab30;
                if (z->c <= z->lb || z->p[z->c - 1] != 'l') goto lab30;
                z->c--;
                if (i_p2 > z->c) goto lab30;
                break;
            lab30:
                z->c = z->l - v_31;
                if (!r_I(z)) goto lab29;
                if (z->c <= z->lb || z->p[z->c - 1] != 's') goto lab29;
                z->c--;
                if (i_p3 > z->c) goto lab29;
                {
                    int v_32 = z->l - z->c;
                    if (in_grouping_b_U(z, g_vowel, 97, 601, 0)) goto lab29;
                    z->c = z->l - v_32;
                }
                {
                    int v_33 = z->l - z->c;
                    {
                        int v_34 = z->l - z->c;
                        if (!(eq_s_b(z, 6, s_7))) goto lab31;
                        z->c = z->l - v_34;
                    }
                    goto lab29;
                lab31:
                    z->c = z->l - v_33;
                }
            } while (0);
            z->bra = z->c;
            {
                int ret = slice_del(z);
                if (ret < 0) return ret;
            }
            b_vowel_ending = 0;
            break;
        lab29:
            z->c = z->l - v_30;
            z->ket = z->c;
            if (!r_I(z)) goto lab28;
            {
                int v_35 = z->l - z->c;
                if (out_grouping_b_U(z, g_vowel, 97, 601, 0)) goto lab28;
                z->c = z->l - v_35;
            }
            if (i_p3 > z->c) goto lab28;
            z->bra = z->c;
            {
                int ret = slice_del(z);
                if (ret < 0) return ret;
            }
            b_vowel_ending = 1;
        } while (0);
    lab28:
        z->c = z->l - v_29;
    }
    {
        int v_36 = z->l - z->c;
        z->ket = z->c;
        if (z->c <= z->lb || z->p[z->c - 1] != 'r') goto lab32;
        z->c--;
        if (!r_A(z)) goto lab32;
        if (z->c <= z->lb || z->p[z->c - 1] != 'l') goto lab32;
        z->c--;
        if (i_p2 > z->c) goto lab32;
        z->bra = z->c;
        {
            int ret = slice_del(z);
            if (ret < 0) return ret;
        }
        b_vowel_ending = 0;
    lab32:
        z->c = z->l - v_36;
    }
    {
        int v_37 = z->l - z->c;
        z->ket = z->c;
        do {
            int v_38 = z->l - z->c;
            if (!r_A(z)) goto lab34;
            break;
        lab34:
            z->c = z->l - v_38;
            if (!r_I(z)) goto lab33;
        } while (0);
        {
            int v_39 = z->l - z->c;
            if (out_grouping_b_U(z, g_vowel, 97, 601, 0)) goto lab33;
            z->c = z->l - v_39;
        }
        if (i_p3 > z->c) goto lab33;
        z->bra = z->c;
        {
            int ret = slice_del(z);
            if (ret < 0) return ret;
        }
        b_vowel_ending = 0;
    lab33:
        z->c = z->l - v_37;
    }
    {
        int v_40 = z->l - z->c;
        if (!b_vowel_ending) goto lab35;
        z->ket = z->c;
        if (z->c <= z->lb || (z->p[z->c - 1] != 121 && z->p[z->c - 1] != 159)) goto lab35;
        among_var = find_among_b(z, a_4);
        if (!among_var) goto lab35;
        z->bra = z->c;
        if (i_protect > z->c) goto lab35;
        {
            int v_41 = z->l - z->c;
            {
                int ret = out_grouping_b_U(z, g_vowel, 97, 601, 1);
                if (ret < 0) goto lab35;
                z->c -= ret;
            }
            {
                int ret = out_grouping_b_U(z, g_vowel, 97, 601, 1);
                if (ret < 0) goto lab35;
                z->c -= ret;
            }
            z->c = z->l - v_41;
        }
        switch (among_var) {
            case 1:
                {
                    int ret = slice_from_s(z, 1, s_8);
                    if (ret < 0) return ret;
                }
                break;
            case 2:
                {
                    int v_42 = z->l - z->c;
                    if (in_grouping_b_U(z, g_soft_vowel, 105, 601, 0)) goto lab35;
                    z->c = z->l - v_42;
                }
                {
                    int ret = slice_from_s(z, 1, s_9);
                    if (ret < 0) return ret;
                }
                break;
        }
    lab35:
        z->c = z->l - v_40;
    }
    z->c = z->lb;
    return 1;
}
