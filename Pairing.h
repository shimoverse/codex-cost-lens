#ifndef COST_LENS_PAIRING_H
#define COST_LENS_PAIRING_H

#include <stdint.h>

// The secret is two big-endian P-256 scalars, ephemeral first, password second.
int lens_pair_secret(const uint8_t code[6], uint8_t secret[64]);

// A null peer requests the local public message. Otherwise derive the shared point.
int lens_pair_point(const uint8_t secret[64], int server, const uint8_t *peer,
                    uint8_t point[65]);

#endif
