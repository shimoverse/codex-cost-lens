#include "Pairing.h"
#include <openssl/bn.h>
#include <openssl/crypto.h>
#include <openssl/ec.h>
#include <openssl/evp.h>
#include <openssl/obj_mac.h>

// RFC 9382 section 6, P-256 M and N. Wire messages always use uncompressed SEC1.
static const char M[] = "02886e2f97ace46e55ba9d" "d7242579f2993b64e16ef3"
                        "dcab95afd497333d8fa12f";
static const char N[] = "03d8bbd6c639c62937b04d" "997f38c3770719c629d701"
                        "4d49a24b4f98baa1292b49";

int lens_pair_secret(const uint8_t code[6], uint8_t secret[64]) {
    // Cost Lens v1 maps six ASCII digits to w using scrypt with a domain label.
    // Reduce a wide output to avoid bias near the P-256 group order.
    static const uint8_t salt[] = "Cost Lens pairing v1";
    uint8_t wide[64];
    int ok = 0;
    EC_GROUP *group = EC_GROUP_new_by_curve_name(NID_X9_62_prime256v1);
    BN_CTX *ctx = BN_CTX_secure_new();
    BIGNUM *scalar = BN_secure_new();
    if (!group || !ctx || !scalar) goto done;
    const BIGNUM *order = EC_GROUP_get0_order(group);
    BN_set_flags(scalar, BN_FLG_CONSTTIME);
    if (!EVP_PBE_scrypt((const char *)code, 6, salt, sizeof(salt)-1,
                        16384, 8, 1, 32 * 1024 * 1024, wide, sizeof(wide)) ||
        !BN_bin2bn(wide, sizeof(wide), scalar) ||
        !BN_nnmod(scalar, scalar, order, ctx) || BN_is_zero(scalar) ||
        BN_bn2binpad(scalar, secret + 32, 32) != 32) goto done;
    do {
        if (!BN_priv_rand_range(scalar, order)) goto done;
    } while (BN_is_zero(scalar));
    ok = BN_bn2binpad(scalar, secret, 32) == 32;
done:
    OPENSSL_cleanse(wide, sizeof(wide));
    if (!ok) OPENSSL_cleanse(secret, 64);
    BN_clear_free(scalar);
    BN_CTX_free(ctx);
    EC_GROUP_free(group);
    return ok;
}

int lens_pair_point(const uint8_t secret[64], int server, const uint8_t *peer,
                    uint8_t point[65]) {
    int ok = 0;
    EC_GROUP *group = EC_GROUP_new_by_curve_name(NID_X9_62_prime256v1);
    BN_CTX *ctx = BN_CTX_secure_new();
    BIGNUM *x = BN_secure_new(), *w = BN_secure_new();
    EC_POINT *mask = NULL, *p = NULL;
    if (!group || !ctx || !x || !w) goto done;
    const BIGNUM *order = EC_GROUP_get0_order(group);
    BN_set_flags(x, BN_FLG_CONSTTIME);
    BN_set_flags(w, BN_FLG_CONSTTIME);
    if (!BN_bin2bn(secret, 32, x) || !BN_bin2bn(secret + 32, 32, w) ||
        BN_is_zero(x) || BN_cmp(x, order) >= 0 ||
        BN_is_zero(w) || BN_cmp(w, order) >= 0) goto done;

    // A (client) sends xP + wM and receives yP + wN. B reverses the masks.
    const char *base = (peer ? !server : server) ? N : M;
    mask = EC_POINT_hex2point(group, base, NULL, ctx);
    p = EC_POINT_new(group);
    if (!mask || !p) goto done;
    if (peer) {
        // P-256 has cofactor one. Reject noncanonical, invalid and identity points.
        if (peer[0] != 4 || !EC_POINT_oct2point(group, p, peer, 65, ctx) ||
            EC_POINT_is_on_curve(group, p, ctx) != 1 || EC_POINT_is_at_infinity(group, p) ||
            !EC_POINT_invert(group, mask, ctx)) goto done;
    } else if (!EC_POINT_mul(group, p, x, NULL, NULL, ctx)) goto done;

    // Use single-scalar EC_POINT_mul operations for secret scalars.
    if (!EC_POINT_mul(group, mask, NULL, mask, w, ctx) ||
        !EC_POINT_add(group, p, p, mask, ctx) || EC_POINT_is_at_infinity(group, p)) goto done;
    if (peer && !EC_POINT_mul(group, p, NULL, p, x, ctx)) goto done;
    ok = EC_POINT_point2oct(group, p, POINT_CONVERSION_UNCOMPRESSED, point, 65, ctx) == 65;
done:
    if (!ok) OPENSSL_cleanse(point, 65);
    EC_POINT_clear_free(p);
    EC_POINT_clear_free(mask);
    BN_clear_free(x);
    BN_clear_free(w);
    BN_CTX_free(ctx);
    EC_GROUP_free(group);
    return ok;
}
