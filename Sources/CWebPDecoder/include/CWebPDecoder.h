#ifndef CWEBPDECODER_H
#define CWEBPDECODER_H

#include <stddef.h>
#include <stdint.h>

/// Decodes a WebP image and shrinks it so that its longer side is at most `max_pixel_size`
/// (never enlarges; 0 keeps the original size). Returns premultiplied RGBA rows without padding
/// (`width * 4` bytes each), or NULL if the data is not a decodable WebP image.
/// Release the result with `cwebp_free`.
uint8_t *cwebp_decode_rgba(const uint8_t *data, size_t size, int max_pixel_size,
                           int *out_width, int *out_height);

void cwebp_free(uint8_t *pixels);

#endif
