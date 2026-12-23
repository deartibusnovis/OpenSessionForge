#include "fonts.h"

#include <dwrite_1.h>
#include <wrl/client.h>

#include <string>

#include "utils.h"

using Microsoft::WRL::ComPtr;

namespace {

std::string FamilyName(IDWriteFontFamily* family) {
  ComPtr<IDWriteLocalizedStrings> names;
  if (FAILED(family->GetFamilyNames(&names)) || names->GetCount() == 0) {
    return "";
  }
  UINT32 index = 0;
  BOOL exists = FALSE;
  if (FAILED(names->FindLocaleName(L"en-us", &index, &exists)) || !exists) {
    index = 0;
  }
  UINT32 length = 0;
  if (FAILED(names->GetStringLength(index, &length))) {
    return "";
  }
  std::wstring name(length + 1, L'\0');
  if (FAILED(names->GetString(index, name.data(), length + 1))) {
    return "";
  }
  return Utf8FromUtf16(name.c_str());
}

}  // namespace

flutter::EncodableList InstalledFonts() {
  flutter::EncodableList fonts;
  ComPtr<IDWriteFactory> factory;
  ComPtr<IDWriteFontCollection> collection;
  if (FAILED(DWriteCreateFactory(
          DWRITE_FACTORY_TYPE_SHARED, __uuidof(IDWriteFactory),
          reinterpret_cast<IUnknown**>(factory.GetAddressOf()))) ||
      FAILED(factory->GetSystemFontCollection(&collection))) {
    return fonts;
  }
  const UINT32 count = collection->GetFontFamilyCount();
  for (UINT32 i = 0; i < count; ++i) {
    ComPtr<IDWriteFontFamily> family;
    ComPtr<IDWriteFont> font;
    ComPtr<IDWriteFont1> font1;
    if (FAILED(collection->GetFontFamily(i, &family)) ||
        FAILED(family->GetFirstMatchingFont(
            DWRITE_FONT_WEIGHT_NORMAL, DWRITE_FONT_STRETCH_NORMAL,
            DWRITE_FONT_STYLE_NORMAL, &font)) ||
        font->IsSymbolFont()) {
      continue;
    }
    const std::string name = FamilyName(family.Get());
    if (name.empty()) {
      continue;
    }
    const bool monospaced =
        SUCCEEDED(font.As(&font1)) && font1->IsMonospacedFont();
    fonts.push_back(flutter::EncodableValue(flutter::EncodableMap{
        {flutter::EncodableValue("nome"), flutter::EncodableValue(name)},
        {flutter::EncodableValue("fisso"),
         flutter::EncodableValue(monospaced)},
    }));
  }
  return fonts;
}
