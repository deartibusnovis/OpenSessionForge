#ifndef RUNNER_FONTS_H_
#define RUNNER_FONTS_H_

#include <flutter/encodable_value.h>

// Font families installed in Windows, symbol fonts excluded, each as a map with
// "nome" (family name) and "fisso" (true when monospaced). Uses DirectWrite,
// the same source Flutter resolves family names from. Empty on failure.
flutter::EncodableList InstalledFonts();

#endif  // RUNNER_FONTS_H_
