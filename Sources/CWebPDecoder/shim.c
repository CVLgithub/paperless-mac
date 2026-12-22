#include "CWebPDecoder.h"

#include "src/webp/decode.h"

uint8_t *cwebp_decode_rgba(const uint8_t *data, size_t size, int max_pixel_size,
                           int *out_width, int *out_height) {
  WebPDecoderConfig config;
  if (data == NULL || !WebPInitDecoderConfig(&config)) return NULL;
  if (WebPGetFeatures(data, size, &config.input) != VP8_STATUS_OK) return NULL;
  if (config.input.has_animation) return NULL;

  int width = config.input.width;
  int height = config.input.height;
  const int longest = width > height ? width : height;
  if (max_pixel_size > 0 && longest > max_pixel_size) {
    width = (int)(((int64_t)width * max_pixel_size + longest / 2) / longest);
    height = (int)(((int64_t)height * max_pixel_size + longest / 2) / longest);
    if (width < 1) width = 1;
    if (height < 1) height = 1;
    config.options.use_scaling = 1;
    config.options.scaled_width = width;
    config.options.scaled_height = height;
  }

  config.output.colorspace = MODE_rgbA;  // premultiplied alpha
  if (WebPDecode(data, size, &config) != VP8_STATUS_OK) {
    WebPFreeDecBuffer(&config.output);
    return NULL;
  }

  // The library allocates tightly packed rows (stride == width * 4) for its own RGBA buffers.
  if (config.output.u.RGBA.stride != width * 4) {
    WebPFreeDecBuffer(&config.output);
    return NULL;
  }
  *out_width = width;
  *out_height = height;
  return config.output.u.RGBA.rgba;  // ownership moves to the caller
}

void cwebp_free(uint8_t *pixels) { WebPFree(pixels); }
