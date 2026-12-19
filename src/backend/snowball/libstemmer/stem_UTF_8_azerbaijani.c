/* Generated from azerbaijani.sbl by Snowball 3.2.1 - https://snowballstem.org/ */

#include "stem_UTF_8_azerbaijani.h"

#include <stddef.h>

#include "snowball_runtime.h"

struct SN_local {
    struct SN_env z;
    int i_p5;
    int i_p4;
};

typedef struct SN_local SN_local;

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
static int r_possible_buffer(struct SN_env * z);
static int r_R_one(struct SN_env * z);
static int r_I(struct SN_env * z);
static int r_A(struct SN_env * z);

#define s_2 (s_6 + 1)
#define s_4 (s_8 + 1)
#define s_1 (s_9 + 1)
#define s_3 (s_11 + 2)
#define s_7 (s_10 + 1)
static const symbol s_0[] = { 'y', 'a' };
static const symbol s_5[] = { 0xCC, 0x87 };
static const symbol s_6[] = { 'k', 0xC4, 0xB1 };
static const symbol s_12[] = { 'q' };
static const symbol s_8[] = { 'k', 'i' };
static const symbol s_9[] = { 'd', 0xC9, 0x99 };
static const symbol s_10[] = { 'n', 'd', 'a' };
static const symbol s_11[] = { 0xC5, 0x9F, 0xC3, 0xBC, 'n', 'a' };

static const unsigned short a_0[] = {
    0x0000 , 0x7174 , 0x0004 , 0x000B , 0x0000 , 0x0007 , 0xC001 , S(7261),
    S(6261), S(C461), S(009F), 0x0000 , 0x0008 , 0xC001 , S(BCC3), S(6B72),
    S(7969), S(99C9)
};

static const unsigned short a_1[] = {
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

static int r_possible_buffer(struct SN_env * z) {
    (void)z;
    do {
        int v_1 = z->l - z->c;
        if (z->c <= z->lb || z->p[z->c - 1] != 's') goto lab0;
        z->c--;
        if (in_grouping_b_U(z, g_vowel, 97, 601, 0)) goto lab0;
        break;
    lab0:
        z->c = z->l - v_1;
        if (z->c <= z->lb || z->p[z->c - 1] != 'y') goto lab1;
        z->c--;
        if (in_grouping_b_U(z, g_vowel, 97, 601, 0)) goto lab1;
        break;
    lab1:
        z->c = z->l - v_1;
        if (z->c <= z->lb || z->p[z->c - 1] != 'n') return 0;
        z->c--;
        {
            int ret = r_n_buffer(z);
            if (ret == 0) return ret;
        }
    } while (0);
    return 1;
}

static int r_R_one(struct SN_env * z) {
    (void)z;
    do {
        int v_1 = z->l - z->c;
        {
            int v_2 = z->l - z->c;
            if (!r_possible_buffer(z)) goto lab0;
            z->c = z->l - v_2;
        }
        if (((SN_local *)z)->i_p5 > z->c) goto lab0;
        break;
    lab0:
        z->c = z->l - v_1;
        {
            int v_3 = z->l - z->c;
            {
                int v_4 = z->l - z->c;
                if (!r_possible_buffer(z)) goto lab1;
                z->c = z->l - v_4;
            }
            return 0;
        lab1:
            z->c = z->l - v_3;
        }
        if (((SN_local *)z)->i_p4 > z->c) return 0;
    } while (0);
    return 1;
}

static int r_A(struct SN_env * z) {
    (void)z;
    do {
        int v_1 = z->l - z->c;
        if (z->c <= z->lb || z->p[z->c - 1] != 'a') goto lab0;
        z->c--;
        {
            int v_2 = z->l - z->c;
            if (out_grouping_b_U(z, g_vowel, 97, 601, 1) < 0) goto lab0;
            if (in_grouping_b_U(z, g_back_vowel, 97, 305, 0)) goto lab0;
            z->c = z->l - v_2;
        }
        break;
    lab0:
        z->c = z->l - v_1;
        if (!(eq_s_b(z, 2, s_1))) return 0;
        {
            int v_3 = z->l - z->c;
            if (out_grouping_b_U(z, g_vowel, 97, 601, 1) < 0) return 0;
            if (in_grouping_b_U(z, g_front_vowel, 101, 601, 0)) return 0;
            z->c = z->l - v_3;
        }
    } while (0);
    return 1;
}

static int r_I(struct SN_env * z) {
    (void)z;
    do {
        int v_1 = z->l - z->c;
        if (!(eq_s_b(z, 2, s_2))) goto lab0;
        {
            int v_2 = z->l - z->c;
            if (out_grouping_b_U(z, g_vowel, 97, 601, 1) < 0) goto lab0;
            if (in_grouping_b_U(z, g_ai_vowel, 97, 305, 0)) goto lab0;
            z->c = z->l - v_2;
        }
        break;
    lab0:
        z->c = z->l - v_1;
        if (z->c <= z->lb || z->p[z->c - 1] != 'i') goto lab1;
        z->c--;
        {
            int v_3 = z->l - z->c;
            if (out_grouping_b_U(z, g_vowel, 97, 601, 1) < 0) goto lab1;
            if (in_grouping_b_U(z, g_ei_vowel, 101, 601, 0)) goto lab1;
            z->c = z->l - v_3;
        }
        break;
    lab1:
        z->c = z->l - v_1;
        if (z->c <= z->lb || z->p[z->c - 1] != 'u') goto lab2;
        z->c--;
        {
            int v_4 = z->l - z->c;
            if (out_grouping_b_U(z, g_vowel, 97, 601, 1) < 0) goto lab2;
            if (in_grouping_b_U(z, g_ou_vowel, 111, 117, 0)) goto lab2;
            z->c = z->l - v_4;
        }
        break;
    lab2:
        z->c = z->l - v_1;
        if (!(eq_s_b(z, 2, s_3))) return 0;
        {
            int v_5 = z->l - z->c;
            if (out_grouping_b_U(z, g_vowel, 97, 601, 1) < 0) return 0;
            if (in_grouping_b_U(z, g_round_front_vowel, 246, 252, 0)) return 0;
            z->c = z->l - v_5;
        }
    } while (0);
    return 1;
}

extern int azerbaijani_UTF_8_stem(struct SN_env * z) {
    int among_var;
    int b_vowel_ending;
    int i_protect;
    int i_p2;
    {
        int v_1 = z->c;
        z->bra = z->c;
        if (!(eq_s(z, 2, s_2))) goto lab1;
        z->ket = z->c;
        {
            int ret = slice_from_s(z, 1, s_4);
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
                int v_4 = z->c;
                if (z->c == z->l || z->p[z->c] != 'i') goto lab4;
                z->c++;
                z->bra = z->c;
                if (!(eq_s(z, 2, s_5))) goto lab4;
                z->ket = z->c;
                {
                    int ret = slice_del(z);
                    if (ret < 0) return ret;
                }
                z->c = v_4;
                break;
            lab4:
                z->c = v_4;
                {
                    int ret = skip_utf8(z->p, z->c, z->l, 1);
                    if (ret < 0) goto lab3;
                    z->c = ret;
                }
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
        int v_5 = z->c;
        {
            int i; for (i = 2; i > 0; i--) {
                {
                    int ret = out_grouping_U(z, g_vowel, 97, 601, 1);
                    if (ret < 0) return 0;
                    z->c += ret;
                }
            }
        }
        z->c = v_5;
    }
    i_p2 = z->l;
    ((SN_local *)z)->i_p4 = z->l;
    ((SN_local *)z)->i_p5 = z->l;
    {
        int v_6 = z->c;
        {
            int ret = skip_utf8(z->p, z->c, z->l, 2);
            if (ret < 0) goto lab6;
            z->c = ret;
        }
        i_p2 = z->c;
    lab6:
        z->c = v_6;
    }
    {
        int v_7 = z->c;
        {
            int ret = skip_utf8(z->p, z->c, z->l, 4);
            if (ret < 0) goto lab7;
            z->c = ret;
        }
        ((SN_local *)z)->i_p4 = z->c;
    lab7:
        z->c = v_7;
    }
    {
        int v_8 = z->c;
        {
            int ret = skip_utf8(z->p, z->c, z->l, 5);
            if (ret < 0) goto lab8;
            z->c = ret;
        }
        ((SN_local *)z)->i_p5 = z->c;
    lab8:
        z->c = v_8;
    }
    i_protect = 0;
    {
        int v_9 = z->c;
        if (z->c + 7 >= z->l || (z->p[z->c + 7] != 159 && z->p[z->c + 7] != 201)) goto lab9;
        if (!find_among(z, a_0)) goto lab9;
        i_protect = z->c;
    lab9:
        z->c = v_9;
    }
    if (i_p2 >= i_protect) goto lab10;
    i_p2 = i_protect;
lab10:
    if (((SN_local *)z)->i_p4 >= i_protect) goto lab11;
    ((SN_local *)z)->i_p4 = i_protect;
lab11:
    if (((SN_local *)z)->i_p5 >= i_protect) goto lab12;
    ((SN_local *)z)->i_p5 = i_protect;
lab12:
    z->lb = z->c; z->c = z->l;
    {
        int v_10 = z->l - z->c;
        z->ket = z->c;
        if (z->c <= z->lb || z->p[z->c - 1] != 'r') goto lab14;
        z->c--;
        if (!r_I(z)) goto lab14;
        if (z->c <= z->lb || z->p[z->c - 1] != 'd') goto lab14;
        z->c--;
        if (i_p2 > z->c) goto lab14;
        z->bra = z->c;
        {
            int ret = slice_del(z);
            if (ret < 0) return ret;
        }
        b_vowel_ending = 0;
    lab14:
        z->c = z->l - v_10;
    }
    {
        int v_11 = z->l - z->c;
        z->ket = z->c;
        do {
            int v_12 = z->l - z->c;
            if (!(eq_s_b(z, 3, s_6))) goto lab16;
            {
                int v_13 = z->l - z->c;
                if (!(eq_s_b(z, 2, s_7))) goto lab16;
                z->c = z->l - v_13;
            }
            break;
        lab16:
            z->c = z->l - v_12;
            if (!(eq_s_b(z, 2, s_8))) goto lab15;
            {
                int v_14 = z->l - z->c;
                if (!(eq_s_b(z, 3, s_9))) goto lab15;
                z->c = z->l - v_14;
            }
        } while (0);
        z->bra = z->c;
        {
            int ret = slice_del(z);
            if (ret < 0) return ret;
        }
        b_vowel_ending = 0;
    lab15:
        z->c = z->l - v_11;
    }
    {
        int v_15 = z->l - z->c;
        do {
            int v_16 = z->l - z->c;
            z->ket = z->c;
            do {
                int v_17 = z->l - z->c;
                if (z->c <= z->lb || z->p[z->c - 1] != 'n') goto lab19;
                z->c--;
                if (!r_A(z)) goto lab19;
                if (!(eq_s_b(z, 2, s_10))) goto lab19;
                break;
            lab19:
                z->c = z->l - v_17;
                if (!r_A(z)) goto lab20;
                if (!(eq_s_b(z, 2, s_10))) goto lab20;
                break;
            lab20:
                z->c = z->l - v_17;
                if (z->c <= z->lb || z->p[z->c - 1] != 'n') goto lab21;
                z->c--;
                if (!r_I(z)) goto lab21;
                if (z->c <= z->lb || z->p[z->c - 1] != 'n') goto lab21;
                z->c--;
                break;
            lab21:
                z->c = z->l - v_17;
                if (!r_A(z)) goto lab22;
                if (z->c <= z->lb || z->p[z->c - 1] != 'n') goto lab22;
                z->c--;
                break;
            lab22:
                z->c = z->l - v_17;
                if (!r_I(z)) goto lab18;
                if (z->c <= z->lb || z->p[z->c - 1] != 'n') goto lab18;
                z->c--;
            } while (0);
            z->bra = z->c;
            {
                int v_18 = z->l - z->c;
                do {
                    int v_19 = z->l - z->c;
                    if (!r_I(z)) goto lab23;
                    if (z->c <= z->lb || z->p[z->c - 1] != 'r') goto lab23;
                    z->c--;
                    if (!r_A(z)) goto lab23;
                    if (z->c <= z->lb || z->p[z->c - 1] != 'l') goto lab23;
                    z->c--;
                    break;
                lab23:
                    z->c = z->l - v_19;
                    if (!r_I(z)) goto lab18;
                    do {
                        int v_20 = z->l - z->c;
                        if (z->c <= z->lb || z->p[z->c - 1] != 's') goto lab24;
                        z->c--;
                        {
                            int v_21 = z->l - z->c;
                            if (in_grouping_b_U(z, g_vowel, 97, 601, 0)) goto lab24;
                            z->c = z->l - v_21;
                        }
                        break;
                    lab24:
                        z->c = z->l - v_20;
                        {
                            int v_22 = z->l - z->c;
                            if (out_grouping_b_U(z, g_vowel, 97, 601, 0)) goto lab18;
                            z->c = z->l - v_22;
                        }
                    } while (0);
                    if (i_p2 > z->c) goto lab18;
                } while (0);
                z->c = z->l - v_18;
            }
            {
                int ret = slice_del(z);
                if (ret < 0) return ret;
            }
            b_vowel_ending = 0;
            break;
        lab18:
            z->c = z->l - v_16;
            z->ket = z->c;
            do {
                int v_23 = z->l - z->c;
                if (z->c <= z->lb || z->p[z->c - 1] != 'n') goto lab26;
                z->c--;
                if (!r_A(z)) goto lab26;
                if (z->c <= z->lb || z->p[z->c - 1] != 'd') goto lab26;
                z->c--;
                if (i_p2 > z->c) goto lab26;
                break;
            lab26:
                z->c = z->l - v_23;
                if (!r_A(z)) goto lab27;
                if (z->c <= z->lb || z->p[z->c - 1] != 'd') goto lab27;
                z->c--;
                if (i_p2 > z->c) goto lab27;
                break;
            lab27:
                z->c = z->l - v_23;
                if (!r_A(z)) goto lab28;
                if (z->c <= z->lb || z->p[z->c - 1] != 'l') goto lab28;
                z->c--;
                do {
                    int v_24 = z->l - z->c;
                    if (z->c <= z->lb || z->p[z->c - 1] != 'y') goto lab29;
                    z->c--;
                    {
                        int v_25 = z->l - z->c;
                        if (in_grouping_b_U(z, g_vowel, 97, 601, 0)) goto lab29;
                        z->c = z->l - v_25;
                    }
                    if (((SN_local *)z)->i_p4 > z->c) goto lab29;
                    break;
                lab29:
                    z->c = z->l - v_24;
                    {
                        int v_26 = z->l - z->c;
                        if (out_grouping_b_U(z, g_vowel, 97, 601, 0)) goto lab28;
                        z->c = z->l - v_26;
                    }
                    if (((SN_local *)z)->i_p4 > z->c) goto lab28;
                } while (0);
                break;
            lab28:
                z->c = z->l - v_23;
                if (z->c <= z->lb || z->p[z->c - 1] != 'n') goto lab30;
                z->c--;
                if (!r_I(z)) goto lab30;
                if (z->c <= z->lb || z->p[z->c - 1] != 'n') goto lab30;
                z->c--;
                {
                    int v_27 = z->l - z->c;
                    if (!r_n_buffer(z)) goto lab30;
                    z->c = z->l - v_27;
                }
                if (((SN_local *)z)->i_p4 > z->c) goto lab30;
                break;
            lab30:
                z->c = z->l - v_23;
                if (!r_A(z)) goto lab31;
                if (z->c <= z->lb || z->p[z->c - 1] != 'y') goto lab31;
                z->c--;
                {
                    int v_28 = z->l - z->c;
                    if (in_grouping_b_U(z, g_vowel, 97, 601, 0)) goto lab31;
                    z->c = z->l - v_28;
                }
                if (((SN_local *)z)->i_p4 > z->c) goto lab31;
                break;
            lab31:
                z->c = z->l - v_23;
                if (!r_I(z)) goto lab25;
                if (z->c <= z->lb || z->p[z->c - 1] != 'n') goto lab25;
                z->c--;
                {
                    int v_29 = z->l - z->c;
                    if (!r_n_buffer(z)) goto lab25;
                    z->c = z->l - v_29;
                }
                if (((SN_local *)z)->i_p4 > z->c) goto lab25;
            } while (0);
            z->bra = z->c;
            {
                int ret = slice_del(z);
                if (ret < 0) return ret;
            }
            b_vowel_ending = 0;
            break;
        lab25:
            z->c = z->l - v_16;
            z->ket = z->c;
            do {
                int v_30 = z->l - z->c;
                if (z->c <= z->lb || z->p[z->c - 1] != 'n') goto lab32;
                z->c--;
                if (!r_I(z)) goto lab32;
                {
                    int v_31 = z->l - z->c;
                    if (out_grouping_b_U(z, g_vowel, 97, 601, 0)) goto lab32;
                    z->c = z->l - v_31;
                }
                if (((SN_local *)z)->i_p4 > z->c) goto lab32;
                break;
            lab32:
                z->c = z->l - v_30;
                if (!r_A(z)) goto lab17;
                {
                    int v_32 = z->l - z->c;
                    if (out_grouping_b_U(z, g_vowel, 97, 601, 0)) goto lab17;
                    z->c = z->l - v_32;
                }
                if (!r_R_one(z)) goto lab17;
            } while (0);
            z->bra = z->c;
            {
                int ret = slice_del(z);
                if (ret < 0) return ret;
            }
            b_vowel_ending = 1;
        } while (0);
    lab17:
        z->c = z->l - v_15;
    }
    {
        int v_33 = z->l - z->c;
        do {
            int v_34 = z->l - z->c;
            z->ket = z->c;
            do {
                int v_35 = z->l - z->c;
                if (!r_I(z)) goto lab35;
                if (z->c <= z->lb || z->p[z->c - 1] != 'r') goto lab35;
                z->c--;
                if (!r_A(z)) goto lab35;
                if (z->c <= z->lb || z->p[z->c - 1] != 'l') goto lab35;
                z->c--;
                if (i_p2 > z->c) goto lab35;
                break;
            lab35:
                z->c = z->l - v_35;
                if (!r_I(z)) goto lab34;
                if (z->c <= z->lb || z->p[z->c - 1] != 's') goto lab34;
                z->c--;
                {
                    int v_36 = z->l - z->c;
                    if (in_grouping_b_U(z, g_vowel, 97, 601, 0)) goto lab34;
                    z->c = z->l - v_36;
                }
                {
                    int v_37 = z->l - z->c;
                    {
                        int v_38 = z->l - z->c;
                        if (!(eq_s_b(z, 6, s_11))) goto lab36;
                        z->c = z->l - v_38;
                    }
                    goto lab34;
                lab36:
                    z->c = z->l - v_37;
                }
                if (((SN_local *)z)->i_p4 > z->c) goto lab34;
            } while (0);
            z->bra = z->c;
            {
                int ret = slice_del(z);
                if (ret < 0) return ret;
            }
            b_vowel_ending = 0;
            break;
        lab34:
            z->c = z->l - v_34;
            z->ket = z->c;
            if (!r_I(z)) goto lab33;
            {
                int v_39 = z->l - z->c;
                if (out_grouping_b_U(z, g_vowel, 97, 601, 0)) goto lab33;
                z->c = z->l - v_39;
            }
            if (!r_R_one(z)) goto lab33;
            z->bra = z->c;
            {
                int ret = slice_del(z);
                if (ret < 0) return ret;
            }
            b_vowel_ending = 1;
        } while (0);
    lab33:
        z->c = z->l - v_33;
    }
    {
        int v_40 = z->l - z->c;
        z->ket = z->c;
        if (z->c <= z->lb || z->p[z->c - 1] != 'r') goto lab37;
        z->c--;
        if (!r_A(z)) goto lab37;
        if (z->c <= z->lb || z->p[z->c - 1] != 'l') goto lab37;
        z->c--;
        if (i_p2 > z->c) goto lab37;
        z->bra = z->c;
        {
            int ret = slice_del(z);
            if (ret < 0) return ret;
        }
        b_vowel_ending = 0;
    lab37:
        z->c = z->l - v_40;
    }
    {
        int v_41 = z->l - z->c;
        z->ket = z->c;
        do {
            int v_42 = z->l - z->c;
            if (!r_A(z)) goto lab39;
            break;
        lab39:
            z->c = z->l - v_42;
            if (!r_I(z)) goto lab38;
        } while (0);
        {
            int v_43 = z->l - z->c;
            if (out_grouping_b_U(z, g_vowel, 97, 601, 0)) goto lab38;
            z->c = z->l - v_43;
        }
        if (!r_R_one(z)) goto lab38;
        z->bra = z->c;
        {
            int ret = slice_del(z);
            if (ret < 0) return ret;
        }
        b_vowel_ending = 0;
    lab38:
        z->c = z->l - v_41;
    }
    {
        int v_44 = z->l - z->c;
        if (!b_vowel_ending) goto lab40;
        z->ket = z->c;
        if (z->c <= z->lb || (z->p[z->c - 1] != 121 && z->p[z->c - 1] != 159)) goto lab40;
        among_var = find_among_b(z, a_1);
        if (!among_var) goto lab40;
        z->bra = z->c;
        if (i_protect > z->c) goto lab40;
        {
            int v_45 = z->l - z->c;
            {
                int ret = out_grouping_b_U(z, g_vowel, 97, 601, 1);
                if (ret < 0) goto lab40;
                z->c -= ret;
            }
            {
                int ret = out_grouping_b_U(z, g_vowel, 97, 601, 1);
                if (ret < 0) goto lab40;
                z->c -= ret;
            }
            z->c = z->l - v_45;
        }
        switch (among_var) {
            case 1:
                {
                    int ret = slice_from_s(z, 1, s_12);
                    if (ret < 0) return ret;
                }
                break;
            case 2:
                {
                    int v_46 = z->l - z->c;
                    if (in_grouping_b_U(z, g_soft_vowel, 105, 601, 0)) goto lab40;
                    z->c = z->l - v_46;
                }
                {
                    int ret = slice_from_s(z, 1, s_6);
                    if (ret < 0) return ret;
                }
                break;
        }
    lab40:
        z->c = z->l - v_44;
    }
    z->c = z->lb;
    return 1;
}

extern struct SN_env * azerbaijani_UTF_8_create_env(void) {
    return SN_new_env(sizeof(SN_local));
}
