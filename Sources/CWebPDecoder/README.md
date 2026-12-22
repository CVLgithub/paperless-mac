# CWebPDecoder

Decoder-Teil von [libwebp](https://github.com/webmproject/libwebp) 1.6.0 (Commit `4fa21912`, BSD-Lizenz, siehe `COPYING`),
unverändert übernommen. Nicht enthalten sind Encoder, MIPS/MSA- und AVX2-Varianten.

Eigener Code: `shim.c` und `include/CWebPDecoder.h`.

**Warum:** Paperless liefert Vorschaubilder als WebP. macOS kann WebP erst ab Version 11 dekodieren, Catalina also nicht.
