#!/usr/bin/env bash
# BB10Browser GCC 9.3 C++20 backport for WPE WebKit 2.42.x sources.
#
# WPE 2.42 raised the compiler floor to GCC 10.2 for exactly two C++20
# features the BB10 GCC 9.3 toolchain lacks:
#   1. std::span (a libstdc++ 10 header) -> supplied by the gcc9-shim <span>
#      header copied into the source tree and exposed via -isystem.
#   2. Defaulted equality operators "operator== = default" (a GCC 10 language
#      feature) -> expanded here into explicit member-wise comparisons.
#      Explicit operator!= overloads are added where the WPE 2.42.x source
#      expects C++20 rewritten comparisons, which GCC 9.3 does not synthesize
#      from a hand-written operator==.
#
# Every edit is idempotent, and the whole script is a no-op for sources that
# already build with GCC 9.3 (e.g. WPE 2.40.5).
set -euo pipefail

webkit_source="${WEBKIT_SOURCE:?WEBKIT_SOURCE is required}"
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
shim_src="${script_dir}/gcc9-shim"

webkit_common="${webkit_source}/Source/cmake/WebKitCommon.cmake"
if [[ ! -f "${webkit_common}" ]]; then
  echo "WebKitCommon.cmake not found: ${webkit_common}" >&2
  exit 20
fi

if grep -q 'VERSION_LESS "10.2.0"' "${webkit_common}"; then
  echo "Relaxing WebKit GCC 10.2 gate to 9.3 (BB10BROWSER_GCC9_BACKPORT)..."
  sed -i.bak \
    -e 's/VERSION_LESS "10.2.0"/VERSION_LESS "9.3.0"/' \
    -e 's/GCC 10.2 or newer is required to build WebKit/GCC 9.3 or newer is required (BB10BROWSER_GCC9_BACKPORT relaxed the 10.2 gate)/' \
    "${webkit_common}"
fi

if ! grep -q 'BB10BROWSER_GCC9_BACKPORT' "${webkit_common}"; then
  echo "Source does not need the GCC9 C++20 backport (no 10.2 gate): ${webkit_source}"
  exit 0
fi

echo "Installing std::span/std::compare shims into the source tree..."
if [[ ! -f "${shim_src}/span" || ! -f "${shim_src}/tcb_span.hpp" || ! -f "${shim_src}/compare" ]]; then
  echo "gcc9-shim headers not found next to this script: ${shim_src}" >&2
  exit 21
fi
mkdir -p "${webkit_source}/bb10-gcc9-shim"
install_shim_header() {
  local src="$1"
  local dst="$2"
  if [[ ! -f "${dst}" ]] || ! cmp -s "${src}" "${dst}"; then
    cp -f "${src}" "${dst}"
  fi
}
install_shim_header "${shim_src}/span" "${webkit_source}/bb10-gcc9-shim/span"
install_shim_header "${shim_src}/tcb_span.hpp" "${webkit_source}/bb10-gcc9-shim/tcb_span.hpp"
install_shim_header "${shim_src}/compare" "${webkit_source}/bb10-gcc9-shim/compare"

echo "Expanding C++20 defaulted operator== sites for GCC 9.3..."
WEBKIT_SOURCE_FOR_PY="${webkit_source}" python3 - <<'PY'
import os
import re
import sys
from pathlib import Path

root = Path(os.environ["WEBKIT_SOURCE_FOR_PY"])

def method(indent, type_name, members):
    """Member-wise == / != pair for `bool operator==(const T&) const = default;`."""
    pad = " " * indent
    if not members:
        body_eq = f"{pad}bool operator==(const {type_name}&) const {{ return true; }}"
        body_ne = f"{pad}bool operator!=(const {type_name}&) const {{ return false; }}"
        return body_eq + "\n" + body_ne
    cmp = f"\n{pad}        && ".join(f"{m} == other.{m}" for m in members)
    return (
        f"{pad}bool operator==(const {type_name}& other) const\n"
        f"{pad}{{\n"
        f"{pad}    return {cmp};\n"
        f"{pad}}}\n"
        f"{pad}bool operator!=(const {type_name}& other) const {{ return !(*this == other); }}"
    )

# (file, old-line, replacement) triples. old-line strings are exact, including
# indentation, so drift in a future WPE tarball fails loudly instead of
# silently skipping a site.
sites = []

def site_method(path, indent, type_name, members, param="", const_default=None):
    pad = " " * indent
    if const_default is None:
        const_default = f"{pad}bool operator==(const {type_name}&{param}) const = default;"
    sites.append((path, const_default, method(indent, type_name, members)))

# --- WTF ---
site_method("Source/WTF/wtf/text/TextBreakIterator.h", 8, "LineMode", ["behavior"])
site_method("Source/WTF/wtf/text/TextBreakIterator.h", 8, "CaretMode", [])
site_method("Source/WTF/wtf/text/TextBreakIterator.h", 8, "DeleteMode", [])
site_method("Source/WTF/wtf/text/TextBreakIterator.h", 8, "CharacterMode", [])
site_method("Source/WTF/wtf/text/TextBreakIterator.h", 8, "PriorContext", ["m_priorContext"], param=" other")

# --- WebCore/platform/graphics ---
p = "Source/WebCore/platform/graphics/PathSegmentData.h"
site_method(p, 4, "PathMoveTo", ["point"])
site_method(p, 4, "PathLineTo", ["point"])
site_method(p, 4, "PathQuadCurveTo", ["controlPoint", "endPoint"])
site_method(p, 4, "PathBezierCurveTo", ["controlPoint1", "controlPoint2", "endPoint"])
site_method(p, 4, "PathArcTo", ["controlPoint1", "controlPoint2", "radius"])
site_method(p, 4, "PathArc", ["center", "radius", "startAngle", "endAngle", "direction"])
site_method(p, 4, "PathEllipse", ["center", "radiusX", "radiusY", "rotation", "startAngle", "endAngle", "direction"])
site_method(p, 4, "PathEllipseInRect", ["rect"])
site_method(p, 4, "PathRect", ["rect"])
site_method(p, 4, "PathRoundedRect", ["roundedRect", "strategy"])
site_method(p, 4, "PathDataLine", ["start", "end"])
site_method(p, 4, "PathDataQuadCurve", ["start", "controlPoint", "endPoint"])
site_method(p, 4, "PathDataBezierCurve", ["start", "controlPoint1", "controlPoint2", "endPoint"])
site_method(p, 4, "PathDataArc", ["start", "controlPoint1", "controlPoint2", "radius"])
site_method(p, 4, "PathCloseSubpath", [])

site_method("Source/WebCore/platform/graphics/PathSegment.h", 4, "PathSegment", ["m_data"])
site_method("Source/WebCore/platform/graphics/SystemFallbackFontCache.h", 4, "CharacterFallbackMapKey",
            ["locale", "character", "isForPlatformFont", "resolvedEmojiPolicy"], param=" other")
site_method("Source/WebCore/platform/graphics/filters/FEComponentTransfer.h", 4, "ComponentTransferFunction",
            ["type", "slope", "intercept", "amplitude", "exponent", "offset", "tableValues"])

# --- WebCore/svg + rendering ---
site_method("Source/WebCore/svg/SVGPreserveAspectRatioValue.h", 4, "SVGPreserveAspectRatioValue",
            ["m_align", "m_meetOrSlice"])
site_method("Source/WebCore/rendering/MarkedText.h", 4, "MarkedText",
            ["startOffset", "endOffset", "type", "marker", "highlightName", "priority"], param=" other")
site_method("Source/WebCore/rendering/svg/RenderSVGResourceClipper.h", 8, "Inputs",
            ["objectBoundingBox", "clippedContentBounds", "scale", "effectiveZoom", "paintingDisabled"], param=" other")

# ScrollbarColor uses the hidden-friend form.
sites.append((
    "Source/WebCore/rendering/style/ScrollbarColor.h",
    "    friend bool operator==(const ScrollbarColor&, const ScrollbarColor&) = default;",
    "    friend bool operator==(const ScrollbarColor& a, const ScrollbarColor& b)\n"
    "    {\n"
    "        return a.thumbColor == b.thumbColor\n"
    "            && a.trackColor == b.trackColor;\n"
    "    }\n"
    "    friend bool operator!=(const ScrollbarColor& a, const ScrollbarColor& b) { return !(a == b); }",
))


# GCC 9 does not synthesize operator!= from hand-written operator==.
sites.append((
    "Source/WTF/wtf/Int128.h",
    "constexpr bool operator==(UInt128Impl lhs, UInt128Impl rhs) {\n"
    "  return (UInt128Low64(lhs) == UInt128Low64(rhs) &&\n"
    "          UInt128High64(lhs) == UInt128High64(rhs));\n"
    "}\n\n"
    "constexpr bool operator<(UInt128Impl lhs, UInt128Impl rhs) {",
    "constexpr bool operator==(UInt128Impl lhs, UInt128Impl rhs) {\n"
    "  return (UInt128Low64(lhs) == UInt128Low64(rhs) &&\n"
    "          UInt128High64(lhs) == UInt128High64(rhs));\n"
    "}\n\n"
    "constexpr bool operator!=(UInt128Impl lhs, UInt128Impl rhs) { return !(lhs == rhs); }\n\n"
    "constexpr bool operator<(UInt128Impl lhs, UInt128Impl rhs) {",
))
sites.append((
    "Source/WTF/wtf/Int128.h",
    "constexpr bool operator==(Int128Impl lhs, Int128Impl rhs) {\n"
    "  return (Int128Low64(lhs) == Int128Low64(rhs) &&\n"
    "          Int128High64(lhs) == Int128High64(rhs));\n"
    "}\n\n"
    "constexpr bool operator<(Int128Impl lhs, Int128Impl rhs) {",
    "constexpr bool operator==(Int128Impl lhs, Int128Impl rhs) {\n"
    "  return (Int128Low64(lhs) == Int128Low64(rhs) &&\n"
    "          Int128High64(lhs) == Int128High64(rhs));\n"
    "}\n\n"
    "constexpr bool operator!=(Int128Impl lhs, Int128Impl rhs) { return !(lhs == rhs); }\n\n"
    "constexpr bool operator<(Int128Impl lhs, Int128Impl rhs) {",
))
sites.append((
    "Source/WTF/wtf/Seconds.h",
    "    constexpr bool operator==(Seconds other) const\n"
    "    {\n"
    "        return m_value == other.m_value;\n"
    "    }\n"
    "    \n"
    "    constexpr bool operator<(Seconds other) const",
    "    constexpr bool operator==(Seconds other) const\n"
    "    {\n"
    "        return m_value == other.m_value;\n"
    "    }\n"
    "    constexpr bool operator!=(Seconds other) const { return !(*this == other); }\n"
    "    \n"
    "    constexpr bool operator<(Seconds other) const",
))
sites.append((
    "Source/WTF/wtf/Vector.h",
    "template<typename T, size_t inlineCapacityA, typename OverflowHandlerA, size_t minCapacityA, typename MallocA, size_t inlineCapacityB, typename OverflowHandlerB, size_t minCapacityB, typename MallocB>\n"
    "bool operator==(const Vector<T, inlineCapacityA, OverflowHandlerA, minCapacityA, MallocA>& a, const Vector<T, inlineCapacityB, OverflowHandlerB, minCapacityB, MallocB>& b)\n"
    "{\n"
    "    if (a.size() != b.size())\n"
    "        return false;\n"
    "\n"
    "    return VectorTypeOperations<T>::compare(a.data(), b.data(), a.size());\n"
    "}\n"
    "\n"
    "#if ASSERT_ENABLED",
    "template<typename T, size_t inlineCapacityA, typename OverflowHandlerA, size_t minCapacityA, typename MallocA, size_t inlineCapacityB, typename OverflowHandlerB, size_t minCapacityB, typename MallocB>\n"
    "bool operator==(const Vector<T, inlineCapacityA, OverflowHandlerA, minCapacityA, MallocA>& a, const Vector<T, inlineCapacityB, OverflowHandlerB, minCapacityB, MallocB>& b)\n"
    "{\n"
    "    if (a.size() != b.size())\n"
    "        return false;\n"
    "\n"
    "    return VectorTypeOperations<T>::compare(a.data(), b.data(), a.size());\n"
    "}\n"
    "\n"
    "template<typename T, size_t inlineCapacityA, typename OverflowHandlerA, size_t minCapacityA, typename MallocA, size_t inlineCapacityB, typename OverflowHandlerB, size_t minCapacityB, typename MallocB>\n"
    "bool operator!=(const Vector<T, inlineCapacityA, OverflowHandlerA, minCapacityA, MallocA>& a, const Vector<T, inlineCapacityB, OverflowHandlerB, minCapacityB, MallocB>& b)\n"
    "{\n"
    "    return !(a == b);\n"
    "}\n"
    "\n"
    "#if ASSERT_ENABLED",
))
sites.append((
    "Source/WTF/wtf/text/StringView.h",
    "inline bool operator==(StringView a, StringView b) { return equal(a, b); }\n"
    "inline bool operator==(StringView a, ASCIILiteral b) { return equal(a, b); }\n"
    "inline bool operator==(ASCIILiteral a, StringView b) { return equal(b, a); }",
    "inline bool operator==(StringView a, StringView b) { return equal(a, b); }\n"
    "inline bool operator!=(StringView a, StringView b) { return !equal(a, b); }\n"
    "inline bool operator==(StringView a, ASCIILiteral b) { return equal(a, b); }\n"
    "inline bool operator!=(StringView a, ASCIILiteral b) { return !equal(a, b); }\n"
    "inline bool operator==(ASCIILiteral a, StringView b) { return equal(b, a); }\n"
    "inline bool operator!=(ASCIILiteral a, StringView b) { return !equal(b, a); }",
))
sites.append((
    "Source/WTF/wtf/text/WTFString.h",
    "inline bool operator==(const String& a, const String& b) { return equal(a.impl(), b.impl()); }\n"
    "inline bool operator==(const String& a, ASCIILiteral b) { return equal(a.impl(), b); }\n"
    "inline bool operator==(ASCIILiteral a, const String& b) { return equal(b.impl(), a); }\n"
    "template<size_t inlineCapacity> inline bool operator==(const Vector<char, inlineCapacity>& a, const String& b) { return equal(b.impl(), a.data(), a.size()); }\n"
    "template<size_t inlineCapacity> inline bool operator==(const String& a, const Vector<char, inlineCapacity>& b) { return b == a; }",
    "inline bool operator==(const String& a, const String& b) { return equal(a.impl(), b.impl()); }\n"
    "inline bool operator!=(const String& a, const String& b) { return !equal(a.impl(), b.impl()); }\n"
    "inline bool operator==(const String& a, ASCIILiteral b) { return equal(a.impl(), b); }\n"
    "inline bool operator!=(const String& a, ASCIILiteral b) { return !equal(a.impl(), b); }\n"
    "inline bool operator==(ASCIILiteral a, const String& b) { return equal(b.impl(), a); }\n"
    "inline bool operator!=(ASCIILiteral a, const String& b) { return !equal(b.impl(), a); }\n"
    "template<size_t inlineCapacity> inline bool operator==(const Vector<char, inlineCapacity>& a, const String& b) { return equal(b.impl(), a.data(), a.size()); }\n"
    "template<size_t inlineCapacity> inline bool operator!=(const Vector<char, inlineCapacity>& a, const String& b) { return !(a == b); }\n"
    "template<size_t inlineCapacity> inline bool operator==(const String& a, const Vector<char, inlineCapacity>& b) { return b == a; }\n"
    "template<size_t inlineCapacity> inline bool operator!=(const String& a, const Vector<char, inlineCapacity>& b) { return !(a == b); }",
))
sites.append((
    "Source/WTF/wtf/text/WTFString.h",
    "inline String operator\"\" _str(const UChar* characters, size_t length)\n"
    "{\n"
    "    return String(characters, length);\n"
    "}",
    "inline String operator\"\" _str(const char16_t* characters, size_t length)\n"
    "{\n"
    "    return String(reinterpret_cast<const UChar*>(characters), length);\n"
    "}",
))
sites.append((
    "Source/WTF/wtf/text/AtomString.h",
    "inline bool operator==(const AtomString& a, const AtomString& b) { return a.impl() == b.impl(); }\n"
    "inline bool operator==(const AtomString& a, ASCIILiteral b) { return WTF::equal(a.impl(), b); }\n"
    "inline bool operator==(const AtomString& a, const Vector<UChar>& b) { return a.impl() && equal(a.impl(), b.data(), b.size()); }    \n"
    "inline bool operator==(const AtomString& a, const String& b) { return equal(a.impl(), b.impl()); }\n"
    "inline bool operator==(const String& a, const AtomString& b) { return equal(a.impl(), b.impl()); }\n"
    "inline bool operator==(const Vector<UChar>& a, const AtomString& b) { return b == a; }",
    "inline bool operator==(const AtomString& a, const AtomString& b) { return a.impl() == b.impl(); }\n"
    "inline bool operator!=(const AtomString& a, const AtomString& b) { return !(a == b); }\n"
    "inline bool operator==(const AtomString& a, ASCIILiteral b) { return WTF::equal(a.impl(), b); }\n"
    "inline bool operator!=(const AtomString& a, ASCIILiteral b) { return !(a == b); }\n"
    "inline bool operator==(const AtomString& a, const Vector<UChar>& b) { return a.impl() && equal(a.impl(), b.data(), b.size()); }    \n"
    "inline bool operator!=(const AtomString& a, const Vector<UChar>& b) { return !(a == b); }\n"
    "inline bool operator==(const AtomString& a, const String& b) { return equal(a.impl(), b.impl()); }\n"
    "inline bool operator!=(const AtomString& a, const String& b) { return !(a == b); }\n"
    "inline bool operator==(const String& a, const AtomString& b) { return equal(a.impl(), b.impl()); }\n"
    "inline bool operator!=(const String& a, const AtomString& b) { return !(a == b); }\n"
    "inline bool operator==(const Vector<UChar>& a, const AtomString& b) { return b == a; }\n"
    "inline bool operator!=(const Vector<UChar>& a, const AtomString& b) { return !(a == b); }",
))
sites.append((
    "Source/WebCore/platform/LayoutUnit.h",
    "inline bool operator==(const LayoutUnit& a, const LayoutUnit& b)\n"
    "{\n"
    "    return a.rawValue() == b.rawValue();\n"
    "}\n"
    "\n"
    "inline bool operator==(const LayoutUnit& a, int b)\n"
    "{\n"
    "    return a == LayoutUnit(b);\n"
    "}\n"
    "\n"
    "inline bool operator==(const int a, const LayoutUnit& b)\n"
    "{\n"
    "    return LayoutUnit(a) == b;\n"
    "}\n"
    "\n"
    "inline bool operator==(const LayoutUnit& a, float b)\n"
    "{\n"
    "    return a.toFloat() == b;\n"
    "}\n"
    "\n"
    "inline bool operator==(const float a, const LayoutUnit& b)\n"
    "{\n"
    "    return a == b.toFloat();\n"
    "}\n"
    "\n"
    "// For multiplication that's prone to overflow, this bounds it to LayoutUnit::max() and ::min()",
    "inline bool operator==(const LayoutUnit& a, const LayoutUnit& b)\n"
    "{\n"
    "    return a.rawValue() == b.rawValue();\n"
    "}\n"
    "\n"
    "inline bool operator!=(const LayoutUnit& a, const LayoutUnit& b) { return !(a == b); }\n"
    "\n"
    "inline bool operator==(const LayoutUnit& a, int b)\n"
    "{\n"
    "    return a == LayoutUnit(b);\n"
    "}\n"
    "\n"
    "inline bool operator!=(const LayoutUnit& a, int b) { return !(a == b); }\n"
    "\n"
    "inline bool operator==(const int a, const LayoutUnit& b)\n"
    "{\n"
    "    return LayoutUnit(a) == b;\n"
    "}\n"
    "\n"
    "inline bool operator!=(const int a, const LayoutUnit& b) { return !(a == b); }\n"
    "\n"
    "inline bool operator==(const LayoutUnit& a, float b)\n"
    "{\n"
    "    return a.toFloat() == b;\n"
    "}\n"
    "\n"
    "inline bool operator!=(const LayoutUnit& a, float b) { return !(a == b); }\n"
    "\n"
    "inline bool operator==(const float a, const LayoutUnit& b)\n"
    "{\n"
    "    return a == b.toFloat();\n"
    "}\n"
    "\n"
    "inline bool operator!=(const float a, const LayoutUnit& b) { return !(a == b); }\n"
    "\n"
    "// For multiplication that's prone to overflow, this bounds it to LayoutUnit::max() and ::min()",
))
sites.append((
    "Source/WebCore/platform/graphics/transforms/AffineTransform.h",
    "    bool operator==(const AffineTransform& m2) const\n"
    "    {\n"
    "        return (m_transform[0] == m2.m_transform[0]\n"
    "            && m_transform[1] == m2.m_transform[1]\n"
    "            && m_transform[2] == m2.m_transform[2]\n"
    "            && m_transform[3] == m2.m_transform[3]\n"
    "            && m_transform[4] == m2.m_transform[4]\n"
    "            && m_transform[5] == m2.m_transform[5]);\n"
    "    }\n"
    "\n"
    "    // *this = *this * t (i.e., a multRight)",
    "    bool operator==(const AffineTransform& m2) const\n"
    "    {\n"
    "        return (m_transform[0] == m2.m_transform[0]\n"
    "            && m_transform[1] == m2.m_transform[1]\n"
    "            && m_transform[2] == m2.m_transform[2]\n"
    "            && m_transform[3] == m2.m_transform[3]\n"
    "            && m_transform[4] == m2.m_transform[4]\n"
    "            && m_transform[5] == m2.m_transform[5]);\n"
    "    }\n"
    "\n"
    "    bool operator!=(const AffineTransform& m2) const { return !(*this == m2); }\n"
    "\n"
    "    // *this = *this * t (i.e., a multRight)",
))
sites.append((
    "Source/WebCore/platform/graphics/IntPoint.h",
    "inline bool operator==(const IntPoint& a, const IntPoint& b)\n"
    "{\n"
    "    return a.x() == b.x() && a.y() == b.y();\n"
    "}\n",
    "inline bool operator==(const IntPoint& a, const IntPoint& b)\n"
    "{\n"
    "    return a.x() == b.x() && a.y() == b.y();\n"
    "}\n"
    "inline bool operator!=(const IntPoint& a, const IntPoint& b) { return !(a == b); }\n",
))
sites.append((
    "Source/WebCore/platform/graphics/IntSize.h",
    "constexpr bool operator==(const IntSize& a, const IntSize& b)\n"
    "{\n"
    "    return a.width() == b.width() && a.height() == b.height();\n"
    "}\n",
    "constexpr bool operator==(const IntSize& a, const IntSize& b)\n"
    "{\n"
    "    return a.width() == b.width() && a.height() == b.height();\n"
    "}\n"
    "constexpr bool operator!=(const IntSize& a, const IntSize& b) { return !(a == b); }\n",
))
sites.append((
    "Source/WebCore/platform/graphics/IntRect.h",
    "inline bool operator==(const IntRect& a, const IntRect& b)\n"
    "{\n"
    "    return a.location() == b.location() && a.size() == b.size();\n"
    "}\n",
    "inline bool operator==(const IntRect& a, const IntRect& b)\n"
    "{\n"
    "    return a.location() == b.location() && a.size() == b.size();\n"
    "}\n"
    "inline bool operator!=(const IntRect& a, const IntRect& b) { return !(a == b); }\n",
))
sites.append((
    "Source/WebCore/platform/graphics/FloatPoint.h",
    "inline bool operator==(const FloatPoint& a, const FloatPoint& b)\n"
    "{\n"
    "    return a.x() == b.x() && a.y() == b.y();\n"
    "}\n",
    "inline bool operator==(const FloatPoint& a, const FloatPoint& b)\n"
    "{\n"
    "    return a.x() == b.x() && a.y() == b.y();\n"
    "}\n"
    "inline bool operator!=(const FloatPoint& a, const FloatPoint& b) { return !(a == b); }\n",
))
sites.append((
    "Source/WebCore/platform/graphics/FloatSize.h",
    "inline bool operator==(const FloatSize& a, const FloatSize& b)\n"
    "{\n"
    "    return a.width() == b.width() && a.height() == b.height();\n"
    "}\n",
    "inline bool operator==(const FloatSize& a, const FloatSize& b)\n"
    "{\n"
    "    return a.width() == b.width() && a.height() == b.height();\n"
    "}\n"
    "inline bool operator!=(const FloatSize& a, const FloatSize& b) { return !(a == b); }\n",
))
sites.append((
    "Source/WebCore/platform/graphics/FloatRect.h",
    "inline bool operator==(const FloatRect& a, const FloatRect& b)\n"
    "{\n"
    "    return a.location() == b.location() && a.size() == b.size();\n"
    "}\n",
    "inline bool operator==(const FloatRect& a, const FloatRect& b)\n"
    "{\n"
    "    return a.location() == b.location() && a.size() == b.size();\n"
    "}\n"
    "inline bool operator!=(const FloatRect& a, const FloatRect& b) { return !(a == b); }\n",
))
sites.append((
    "Source/WebCore/platform/graphics/Color.h",
    "inline bool operator==(const Color& a, const Color& b)\n"
    "{\n"
    "    if (a.isOutOfLine() || b.isOutOfLine())\n"
    "        return outOfLineComponentsEqual(a, b);\n"
    "    return a.m_colorAndFlags == b.m_colorAndFlags;\n"
    "}\n",
    "inline bool operator==(const Color& a, const Color& b)\n"
    "{\n"
    "    if (a.isOutOfLine() || b.isOutOfLine())\n"
    "        return outOfLineComponentsEqual(a, b);\n"
    "    return a.m_colorAndFlags == b.m_colorAndFlags;\n"
    "}\n"
    "inline bool operator!=(const Color& a, const Color& b) { return !(a == b); }\n",
))
sites.append((
    "Source/WebCore/rendering/style/GridArea.h",
    "    bool operator==(const GridSpan& o) const\n"
    "    {\n"
    "        return m_type == o.m_type && m_startLine == o.m_startLine && m_endLine == o.m_endLine;\n"
    "    }\n"
    "\n"
    "    unsigned integerSpan() const",
    "    bool operator==(const GridSpan& o) const\n"
    "    {\n"
    "        return m_type == o.m_type && m_startLine == o.m_startLine && m_endLine == o.m_endLine;\n"
    "    }\n"
    "    bool operator!=(const GridSpan& o) const { return !(*this == o); }\n"
    "\n"
    "    unsigned integerSpan() const",
))
sites.append((
    "Source/WebCore/rendering/style/GridArea.h",
    "    bool operator==(const GridArea& o) const\n"
    "    {\n"
    "        return columns == o.columns && rows == o.rows;\n"
    "    }\n"
    "\n"
    "    GridSpan columns;",
    "    bool operator==(const GridArea& o) const\n"
    "    {\n"
    "        return columns == o.columns && rows == o.rows;\n"
    "    }\n"
    "    bool operator!=(const GridArea& o) const { return !(*this == o); }\n"
    "\n"
    "    GridSpan columns;",
))
sites.append((
    "Source/WebCore/rendering/style/GridArea.h",
    "inline bool operator==(const NamedGridAreaMap& a, const NamedGridAreaMap& b) { return a.map == b.map; }\n"
    "\n"
    "} // namespace WebCore",
    "inline bool operator==(const NamedGridAreaMap& a, const NamedGridAreaMap& b) { return a.map == b.map; }\n"
    "inline bool operator!=(const NamedGridAreaMap& a, const NamedGridAreaMap& b) { return !(a == b); }\n"
    "\n"
    "} // namespace WebCore",
))
sites.append((
    "Source/WebCore/rendering/style/StyleGridData.h",
    "inline bool operator==(const NamedGridLinesMap& a, const NamedGridLinesMap& b) { return a.map == b.map; }\n"
    "inline bool operator!=(const NamedGridLinesMap& a, const NamedGridLinesMap& b) { return a.map != b.map; }",
    "inline bool operator==(const NamedGridLinesMap& a, const NamedGridLinesMap& b) { return a.map == b.map; }\n"
    "inline bool operator!=(const NamedGridLinesMap& a, const NamedGridLinesMap& b) { return !(a == b); }",
))
sites.append((
    "Source/WebCore/rendering/style/StyleGridData.h",
    "struct GridTrackEntrySubgrid {\n"
    "    bool operator==(const GridTrackEntrySubgrid&) const\n"
    "    {\n"
    "        return true;\n"
    "    }\n"
    "};",
    "struct GridTrackEntrySubgrid {\n"
    "    bool operator==(const GridTrackEntrySubgrid&) const\n"
    "    {\n"
    "        return true;\n"
    "    }\n"
    "    bool operator!=(const GridTrackEntrySubgrid& other) const { return !(*this == other); }\n"
    "};",
))
sites.append((
    "Source/WebCore/rendering/style/StyleGridData.h",
    "struct GridTrackEntryMasonry {\n"
    "    bool operator==(const GridTrackEntryMasonry&) const\n"
    "    {\n"
    "        return true;\n"
    "    }\n"
    "};",
    "struct GridTrackEntryMasonry {\n"
    "    bool operator==(const GridTrackEntryMasonry&) const\n"
    "    {\n"
    "        return true;\n"
    "    }\n"
    "    bool operator!=(const GridTrackEntryMasonry& other) const { return !(*this == other); }\n"
    "};",
))
sites.append((
    "Source/WebCore/rendering/style/StyleGridData.h",
    "    bool operator==(const GridTrackEntryRepeat& other) const\n"
    "    {\n"
    "        return repeats == other.repeats && list == other.list;\n"
    "    }\n"
    "\n"
    "    unsigned repeats;",
    "    bool operator==(const GridTrackEntryRepeat& other) const\n"
    "    {\n"
    "        return repeats == other.repeats && list == other.list;\n"
    "    }\n"
    "    bool operator!=(const GridTrackEntryRepeat& other) const { return !(*this == other); }\n"
    "\n"
    "    unsigned repeats;",
))
sites.append((
    "Source/WebCore/rendering/style/StyleGridData.h",
    "    bool operator==(const GridTrackEntryAutoRepeat& other) const\n"
    "    {\n"
    "        return type == other.type && list == other.list;\n"
    "    }\n"
    "\n"
    "    AutoRepeatType type;",
    "    bool operator==(const GridTrackEntryAutoRepeat& other) const\n"
    "    {\n"
    "        return type == other.type && list == other.list;\n"
    "    }\n"
    "    bool operator!=(const GridTrackEntryAutoRepeat& other) const { return !(*this == other); }\n"
    "\n"
    "    AutoRepeatType type;",
))
sites.append((
    "Source/WebCore/rendering/style/StyleGridData.h",
    "    bool operator==(const MasonryAutoFlow& other) const\n"
    "    { \n"
    "        return placementAlgorithm == other.placementAlgorithm && placementOrder == other.placementOrder;\n"
    "    }\n"
    "\n"
    "    MasonryAutoFlowPlacementAlgorithm placementAlgorithm;",
    "    bool operator==(const MasonryAutoFlow& other) const\n"
    "    { \n"
    "        return placementAlgorithm == other.placementAlgorithm && placementOrder == other.placementOrder;\n"
    "    }\n"
    "    bool operator!=(const MasonryAutoFlow& other) const { return !(*this == other); }\n"
    "\n"
    "    MasonryAutoFlowPlacementAlgorithm placementAlgorithm;",
))
sites.append((
    "Source/WebCore/rendering/style/StyleGridData.h",
    "inline bool operator==(const GridTrackList& a, const GridTrackList& b) { return a.list == b.list; }\n"
    "inline WTF::TextStream& operator<<(WTF::TextStream& stream, const GridTrackList& list) { return stream << list.list; }",
    "inline bool operator==(const GridTrackList& a, const GridTrackList& b) { return a.list == b.list; }\n"
    "inline bool operator!=(const GridTrackList& a, const GridTrackList& b) { return !(a == b); }\n"
    "inline WTF::TextStream& operator<<(WTF::TextStream& stream, const GridTrackList& list) { return stream << list.list; }",
))
sites.append((
    "Source/WebCore/workers/ScriptBuffer.h",
    "bool operator==(const ScriptBuffer&, const ScriptBuffer&);\n"
    "\n"
    "} // namespace WebCore",
    "bool operator==(const ScriptBuffer&, const ScriptBuffer&);\n"
    "inline bool operator!=(const ScriptBuffer& a, const ScriptBuffer& b) { return !(a == b); }\n"
    "\n"
    "} // namespace WebCore",
))
sites.append((
    "Source/WebCore/css/CSSValueList.h",
    "        constexpr bool operator==(const iterator& other) const { return index == other.index; }\n"
    "\n"
    "        const CSSValueContainingVector& vector;",
    "        constexpr bool operator==(const iterator& other) const { return index == other.index; }\n"
    "        constexpr bool operator!=(const iterator& other) const { return !(*this == other); }\n"
    "\n"
    "        const CSSValueContainingVector& vector;",
))
sites.append((
    "Source/WebCore/css/StyleProperties.h",
    "        bool operator==(std::nullptr_t) const { return index >= properties.propertyCount(); }\n"
    "\n"
    "    private:",
    "        bool operator==(std::nullptr_t) const { return index >= properties.propertyCount(); }\n"
    "        bool operator!=(std::nullptr_t) const { return !(*this == nullptr); }\n"
    "\n"
    "    private:",
))
sites.append((
    "Source/WTF/wtf/SmallSet.h",
    "        T& operator*() { ASSERT(m_index < m_capacity); return static_cast<T&>(m_buffer[m_index]); }\n"
    "        T operator*() const { ASSERT(m_index < m_capacity); return static_cast<T>(m_buffer[m_index]); }\n"
    "        bool operator==(const iterator& other) const { ASSERT(m_buffer == other.m_buffer); return m_index == other.m_index; }\n\n"
    "    private:",
    "        T& operator*() { ASSERT(m_index < m_capacity); return static_cast<T&>(m_buffer[m_index]); }\n"
    "        T operator*() const { ASSERT(m_index < m_capacity); return static_cast<T>(m_buffer[m_index]); }\n"
    "        bool operator==(const iterator& other) const { ASSERT(m_buffer == other.m_buffer); return m_index == other.m_index; }\n"
    "        bool operator!=(const iterator& other) const { return !(*this == other); }\n\n"
    "    private:",
))
sites.append((
    "Source/WTF/wtf/TinyPtrSet.h",
    "        bool operator==(const iterator& other) const { return m_index == other.m_index; }\n\n"
    "    private:",
    "        bool operator==(const iterator& other) const { return m_index == other.m_index; }\n"
    "        bool operator!=(const iterator& other) const { return !(*this == other); }\n\n"
    "    private:",
))
sites.append((
    "Source/WTF/wtf/TinyPtrSet.h",
    "    bool operator==(const TinyPtrSet& other) const\n"
    "    {\n"
    "        if (size() != other.size())\n"
    "            return false;\n"
    "        return isSubsetOf(other);\n"
    "    }\n"
    "    \n"
    "private:",
    "    bool operator==(const TinyPtrSet& other) const\n"
    "    {\n"
    "        if (size() != other.size())\n"
    "            return false;\n"
    "        return isSubsetOf(other);\n"
    "    }\n"
    "    bool operator!=(const TinyPtrSet& other) const { return !(*this == other); }\n"
    "    \n"
    "private:",
))
sites.append((
    "Source/WTF/wtf/IndexedContainerIterator.h",
    "    bool operator==(const IndexedContainerIterator& other) const\n"
    "    {\n"
    "        ASSERT(m_container == other.m_container);\n"
    "        return m_index == other.m_index;\n"
    "    }\n\n"
    "private:",
    "    bool operator==(const IndexedContainerIterator& other) const\n"
    "    {\n"
    "        ASSERT(m_container == other.m_container);\n"
    "        return m_index == other.m_index;\n"
    "    }\n"
    "    bool operator!=(const IndexedContainerIterator& other) const { return !(*this == other); }\n\n"
    "private:",
))
sites.append((
    "Source/WTF/wtf/ListHashSet.h",
    "    // Comparison.\n"
    "    bool operator==(const const_iterator& other) const\n"
    "    {\n"
    "        return m_position == other.m_position;\n"
    "    }\n\n"
    "private:",
    "    // Comparison.\n"
    "    bool operator==(const const_iterator& other) const\n"
    "    {\n"
    "        return m_position == other.m_position;\n"
    "    }\n"
    "    bool operator!=(const const_iterator& other) const { return !(*this == other); }\n\n"
    "private:",
))
sites.append((
    "Source/WTF/wtf/BitSet.h",
    "        constexpr bool operator==(const iterator& other) const\n"
    "        {\n"
    "            return m_index == other.m_index;\n"
    "        }\n"
    "        \n"
    "    private:",
    "        constexpr bool operator==(const iterator& other) const\n"
    "        {\n"
    "            return m_index == other.m_index;\n"
    "        }\n"
    "        constexpr bool operator!=(const iterator& other) const { return !(*this == other); }\n"
    "        \n"
    "    private:",
))
sites.append((
    "Source/WTF/wtf/BitVector.h",
    "        bool operator==(const iterator& other) const\n"
    "        {\n"
    "            return m_index == other.m_index;\n"
    "        }\n"
    "        \n"
    "    private:",
    "        bool operator==(const iterator& other) const\n"
    "        {\n"
    "            return m_index == other.m_index;\n"
    "        }\n"
    "        bool operator!=(const iterator& other) const { return !(*this == other); }\n"
    "        \n"
    "    private:",
))
sites.append((
    "Source/WTF/wtf/Bag.h",
    "        bool operator==(const iterator& other) const\n"
    "        {\n"
    "            return m_node == other.m_node;\n"
    "        }\n\n"
    "    private:",
    "        bool operator==(const iterator& other) const\n"
    "        {\n"
    "            return m_node == other.m_node;\n"
    "        }\n"
    "        bool operator!=(const iterator& other) const { return !(*this == other); }\n\n"
    "    private:",
))
sites.append((
    "Source/WTF/wtf/SegmentedVector.h",
    "        bool operator==(const Iterator& other) const\n"
    "        {\n"
    "            return m_index == other.m_index && &m_vector == &other.m_vector;\n"
    "        }\n\n"
    "        SegmentedVectorIterator& operator=(const SegmentedVectorIterator<T, SegmentSize>& other)",
    "        bool operator==(const Iterator& other) const\n"
    "        {\n"
    "            return m_index == other.m_index && &m_vector == &other.m_vector;\n"
    "        }\n"
    "        bool operator!=(const Iterator& other) const { return !(*this == other); }\n\n"
    "        SegmentedVectorIterator& operator=(const SegmentedVectorIterator<T, SegmentSize>& other)",
))
sites.append((
    "Source/WTF/wtf/WeakHashSet.h",
    "        bool operator==(const WeakHashSetConstIterator& other) const\n"
    "        {\n"
    "            return m_position == other.m_position;\n"
    "        }\n"
    "\n"
    "    private:",
    "        bool operator==(const WeakHashSetConstIterator& other) const\n"
    "        {\n"
    "            return m_position == other.m_position;\n"
    "        }\n"
    "        bool operator!=(const WeakHashSetConstIterator& other) const { return !(*this == other); }\n"
    "\n"
    "    private:",
))
sites.append((
    "Source/WTF/wtf/RefPtr.h",
    "    template<typename T1, typename U, typename V, typename X, typename Y, typename Z>\n"
    "    friend bool operator==(const RefPtr<T1, U, V>&, const RefPtr<X, Y, Z>&);\n"
    "    template<typename T1, typename U, typename V, typename X>\n"
    "    friend bool operator==(const RefPtr<T1, U, V>&, X*);\n"
    "    template<typename T1, typename X, typename Y, typename Z>\n"
    "    friend bool operator==(T1*, const RefPtr<X, Y, Z>&);",
    "    template<typename T1, typename U, typename V, typename X, typename Y, typename Z>\n"
    "    friend bool operator==(const RefPtr<T1, U, V>&, const RefPtr<X, Y, Z>&);\n"
    "    template<typename T1, typename U, typename V, typename X, typename Y, typename Z>\n"
    "    friend bool operator!=(const RefPtr<T1, U, V>&, const RefPtr<X, Y, Z>&);\n"
    "    template<typename T1, typename U, typename V, typename X>\n"
    "    friend bool operator==(const RefPtr<T1, U, V>&, X*);\n"
    "    template<typename T1, typename U, typename V, typename X>\n"
    "    friend bool operator!=(const RefPtr<T1, U, V>&, X*);\n"
    "    template<typename T1, typename X, typename Y, typename Z>\n"
    "    friend bool operator==(T1*, const RefPtr<X, Y, Z>&);\n"
    "    template<typename T1, typename X, typename Y, typename Z>\n"
    "    friend bool operator!=(T1*, const RefPtr<X, Y, Z>&);",
))
sites.append((
    "Source/WTF/wtf/RefPtr.h",
    "template<typename T, typename U, typename V, typename X, typename Y, typename Z>\n"
    "inline bool operator==(const RefPtr<T, U, V>& a, const RefPtr<X, Y, Z>& b)\n"
    "{\n"
    "    return a.m_ptr == b.m_ptr;\n"
    "}\n\n"
    "template<typename T, typename U, typename V, typename X>\n"
    "inline bool operator==(const RefPtr<T, U, V>& a, X* b)\n"
    "{\n"
    "    return a.m_ptr == b;\n"
    "}\n\n"
    "template<typename T, typename X, typename Y, typename Z>\n"
    "inline bool operator==(T* a, const RefPtr<X, Y, Z>& b)\n"
    "{\n"
    "    return a == b.m_ptr;\n"
    "}\n\n"
    "template<typename T, typename U, typename V>\n"
    "inline RefPtr<T, U, V> adoptRef(T* p)",
    "template<typename T, typename U, typename V, typename X, typename Y, typename Z>\n"
    "inline bool operator==(const RefPtr<T, U, V>& a, const RefPtr<X, Y, Z>& b)\n"
    "{\n"
    "    return a.m_ptr == b.m_ptr;\n"
    "}\n"
    "template<typename T, typename U, typename V, typename X, typename Y, typename Z>\n"
    "inline bool operator!=(const RefPtr<T, U, V>& a, const RefPtr<X, Y, Z>& b) { return !(a == b); }\n\n"
    "template<typename T, typename U, typename V, typename X>\n"
    "inline bool operator==(const RefPtr<T, U, V>& a, X* b)\n"
    "{\n"
    "    return a.m_ptr == b;\n"
    "}\n"
    "template<typename T, typename U, typename V, typename X>\n"
    "inline bool operator!=(const RefPtr<T, U, V>& a, X* b) { return !(a == b); }\n\n"
    "template<typename T, typename X, typename Y, typename Z>\n"
    "inline bool operator==(T* a, const RefPtr<X, Y, Z>& b)\n"
    "{\n"
    "    return a == b.m_ptr;\n"
    "}\n"
    "template<typename T, typename X, typename Y, typename Z>\n"
    "inline bool operator!=(T* a, const RefPtr<X, Y, Z>& b) { return !(a == b); }\n\n"
    "template<typename T, typename U, typename V>\n"
    "inline RefPtr<T, U, V> adoptRef(T* p)",
))
sites.append((
    "Source/WTF/wtf/CodePtr.h",
    "    bool operator==(const CodePtr& other) const { return m_value == other.m_value; }\n\n"
    "    // Disallow any casting operations (except for booleans). Instead, the client",
    "    bool operator==(const CodePtr& other) const { return m_value == other.m_value; }\n"
    "    bool operator!=(const CodePtr& other) const { return !(*this == other); }\n\n"
    "    // Disallow any casting operations (except for booleans). Instead, the client",
))
sites.append((
    "Source/WTF/wtf/FunctionPtr.h",
    "    bool operator==(const FunctionPtr& other) const { return m_ptr == other.m_ptr; }\n\n"
    "    FunctionPtr& operator=(Ptr ptr)",
    "    bool operator==(const FunctionPtr& other) const { return m_ptr == other.m_ptr; }\n"
    "    bool operator!=(const FunctionPtr& other) const { return !(*this == other); }\n\n"
    "    FunctionPtr& operator=(Ptr ptr)",
))
sites.append((
    "Source/WTF/wtf/text/StringView.h",
    "    bool operator==(const Iterator&) const;\n\n"
    "private:\n"
    "    enum PositionTag { AtEnd };",
    "    bool operator==(const Iterator&) const;\n"
    "    bool operator!=(const Iterator& other) const { return !(*this == other); }\n\n"
    "private:\n"
    "    enum PositionTag { AtEnd };",
))
sites.append((
    "Source/WTF/wtf/text/StringView.h",
    "    WTF_EXPORT_PRIVATE bool operator==(const Iterator&) const;\n\n"
    "private:\n"
    "    class Impl;",
    "    WTF_EXPORT_PRIVATE bool operator==(const Iterator&) const;\n"
    "    bool operator!=(const Iterator& other) const { return !(*this == other); }\n\n"
    "private:\n"
    "    class Impl;",
))
sites.append((
    "Source/WTF/wtf/text/StringView.h",
    "    bool operator==(const Iterator&) const;\n\n"
    "private:\n"
    "    const void* m_current;",
    "    bool operator==(const Iterator&) const;\n"
    "    bool operator!=(const Iterator& other) const { return !(*this == other); }\n\n"
    "private:\n"
    "    const void* m_current;",
))
sites.append((
    "Source/WTF/wtf/text/StringView.h",
    "    bool operator==(const Iterator&) const;\n\n"
    "private:\n"
    "    StringView m_stringView;",
    "    bool operator==(const Iterator&) const;\n"
    "    bool operator!=(const Iterator& other) const { return !(*this == other); }\n\n"
    "private:\n"
    "    StringView m_stringView;",
))

sites.append((
    "Source/WTF/wtf/text/CodePointIterator.h",
    "    ALWAYS_INLINE bool operator==(const CodePointIterator& other) const\n"
    "    {\n"
    "        return m_begin == other.m_begin\n"
    "            && m_end == other.m_end;\n"
    "    }\n\n"
    "    ALWAYS_INLINE bool atEnd() const",
    "    ALWAYS_INLINE bool operator==(const CodePointIterator& other) const\n"
    "    {\n"
    "        return m_begin == other.m_begin\n"
    "            && m_end == other.m_end;\n"
    "    }\n"
    "    ALWAYS_INLINE bool operator!=(const CodePointIterator& other) const { return !(*this == other); }\n\n"
    "    ALWAYS_INLINE bool atEnd() const",
))

sites.append((
    "Source/JavaScriptCore/heap/Allocator.h",
    "    bool operator==(const Allocator& other) const { return m_localAllocator == other.localAllocator(); }\n"
    "    explicit operator bool() const { return *this != Allocator(); }",
    "    bool operator==(const Allocator& other) const { return m_localAllocator == other.localAllocator(); }\n"
    "    bool operator!=(const Allocator& other) const { return !(*this == other); }\n"
    "    explicit operator bool() const { return *this != Allocator(); }",
))
sites.append((
    "Source/JavaScriptCore/heap/HeapFinalizerCallback.h",
    "    bool operator==(const HeapFinalizerCallback& other) const\n"
    "    {\n"
    "        return m_finalizer == other.m_finalizer\n"
    "            && m_userData == other.m_userData;\n"
    "    }\n"
    "    \n"
    "    explicit operator bool() const",
    "    bool operator==(const HeapFinalizerCallback& other) const\n"
    "    {\n"
    "        return m_finalizer == other.m_finalizer\n"
    "            && m_userData == other.m_userData;\n"
    "    }\n"
    "    bool operator!=(const HeapFinalizerCallback& other) const { return !(*this == other); }\n"
    "    \n"
    "    explicit operator bool() const",
))
sites.append((
    "Source/JavaScriptCore/heap/GCSegmentedArray.h",
    "    bool operator==(const GCSegmentedArrayIterator& other) const\n"
    "    {\n"
    "        return m_currentSegment == other.m_currentSegment && m_currentOffset == other.m_currentOffset;\n"
    "    }\n\n"
    "    GCSegmentedArrayIterator& operator++()",
    "    bool operator==(const GCSegmentedArrayIterator& other) const\n"
    "    {\n"
    "        return m_currentSegment == other.m_currentSegment && m_currentOffset == other.m_currentOffset;\n"
    "    }\n"
    "    bool operator!=(const GCSegmentedArrayIterator& other) const { return !(*this == other); }\n\n"
    "    GCSegmentedArrayIterator& operator++()",
))
sites.append((
    "Source/JavaScriptCore/heap/VisitRaceKey.h",
    "    bool operator==(const VisitRaceKey& other) const\n"
    "    {\n"
    "        return m_cell == other.m_cell\n"
    "            && m_raceName == other.m_raceName;\n"
    "    }\n"
    "    \n"
    "    explicit operator bool() const",
    "    bool operator==(const VisitRaceKey& other) const\n"
    "    {\n"
    "        return m_cell == other.m_cell\n"
    "            && m_raceName == other.m_raceName;\n"
    "    }\n"
    "    bool operator!=(const VisitRaceKey& other) const { return !(*this == other); }\n"
    "    \n"
    "    explicit operator bool() const",
))

sites.append((
    "Source/WTF/wtf/SingleRootGraph.h",
    "    bool operator==(const SingleRootGraphNode& other) const\n"
    "    {\n"
    "        return m_node == other.m_node\n"
    "            && m_isRoot == other.m_isRoot;\n"
    "    }\n\n"
    "    explicit operator bool() const { return *this != SingleRootGraphNode(); }",
    "    bool operator==(const SingleRootGraphNode& other) const\n"
    "    {\n"
    "        return m_node == other.m_node\n"
    "            && m_isRoot == other.m_isRoot;\n"
    "    }\n"
    "    bool operator!=(const SingleRootGraphNode& other) const { return !(*this == other); }\n\n"
    "    explicit operator bool() const { return *this != SingleRootGraphNode(); }",
))

sites.append((
    "Source/JavaScriptCore/b3/air/AirAllocateStackByGraphColoring.cpp",
    "        bool operator==(const CoalescableMove& other) const\n"
    "        {\n"
    "            return src == other.src\n"
    "                && dst == other.dst\n"
    "                && frequency == other.frequency;\n"
    "        }\n\n"
    "        explicit operator bool() const",
    "        bool operator==(const CoalescableMove& other) const\n"
    "        {\n"
    "            return src == other.src\n"
    "                && dst == other.dst\n"
    "                && frequency == other.frequency;\n"
    "        }\n"
    "        bool operator!=(const CoalescableMove& other) const { return !(*this == other); }\n\n"
    "        explicit operator bool() const",
))
sites.append((
    "Source/JavaScriptCore/b3/air/AirArg.h",
    "    bool operator==(const Arg& other) const\n"
    "    {\n"
    "        return m_offset == other.m_offset\n"
    "            && m_kind == other.m_kind\n"
    "            && m_base == other.m_base\n"
    "            && m_index == other.m_index\n"
    "            && m_scale == other.m_scale;\n"
    "    }\n\n"
    "    explicit operator bool() const { return *this != Arg(); }",
    "    bool operator==(const Arg& other) const\n"
    "    {\n"
    "        return m_offset == other.m_offset\n"
    "            && m_kind == other.m_kind\n"
    "            && m_base == other.m_base\n"
    "            && m_index == other.m_index\n"
    "            && m_scale == other.m_scale;\n"
    "    }\n"
    "    bool operator!=(const Arg& other) const { return !(*this == other); }\n\n"
    "    explicit operator bool() const { return *this != Arg(); }",
))
sites.append((
    "Source/JavaScriptCore/b3/air/AirKind.h",
    "    bool operator==(const Kind& other) const\n"
    "    {\n"
    "        return opcode == other.opcode\n"
    "            && effects == other.effects\n"
    "            && spill == other.spill;\n"
    "    }\n"
    "    \n"
    "    unsigned hash() const",
    "    bool operator==(const Kind& other) const\n"
    "    {\n"
    "        return opcode == other.opcode\n"
    "            && effects == other.effects\n"
    "            && spill == other.spill;\n"
    "    }\n"
    "    bool operator!=(const Kind& other) const { return !(*this == other); }\n"
    "    \n"
    "    unsigned hash() const",
))
sites.append((
    "Source/JavaScriptCore/b3/B3CheckSpecial.h",
    "        bool operator==(const Key& other) const\n"
    "        {\n"
    "            return m_kind == other.m_kind\n"
    "                && m_numArgs == other.m_numArgs\n"
    "                && m_stackmapRole == other.m_stackmapRole;\n"
    "        }\n\n"
    "        explicit operator bool() const { return *this != Key(); }",
    "        bool operator==(const Key& other) const\n"
    "        {\n"
    "            return m_kind == other.m_kind\n"
    "                && m_numArgs == other.m_numArgs\n"
    "                && m_stackmapRole == other.m_stackmapRole;\n"
    "        }\n"
    "        bool operator!=(const Key& other) const { return !(*this == other); }\n\n"
    "        explicit operator bool() const { return *this != Key(); }",
))
sites.append((
    "Source/JavaScriptCore/b3/B3GenericFrequentedBlock.h",
    "    bool operator==(const GenericFrequentedBlock& other) const\n"
    "    {\n"
    "        return m_block == other.m_block\n"
    "            && m_frequency == other.m_frequency;\n"
    "    }\n\n"
    "    explicit operator bool() const",
    "    bool operator==(const GenericFrequentedBlock& other) const\n"
    "    {\n"
    "        return m_block == other.m_block\n"
    "            && m_frequency == other.m_frequency;\n"
    "    }\n"
    "    bool operator!=(const GenericFrequentedBlock& other) const { return !(*this == other); }\n\n"
    "    explicit operator bool() const",
))
sites.append((
    "Source/JavaScriptCore/b3/B3ValueKey.h",
    "    bool operator==(const ValueKey& other) const\n"
    "    {\n"
    "        return m_simdInfo == other.m_simdInfo\n"
    "            && m_kind == other.m_kind\n"
    "            && m_type == other.m_type\n"
    "            && u == other.u;\n"
    "    }\n\n"
    "    unsigned hash() const",
    "    bool operator==(const ValueKey& other) const\n"
    "    {\n"
    "        return m_simdInfo == other.m_simdInfo\n"
    "            && m_kind == other.m_kind\n"
    "            && m_type == other.m_type\n"
    "            && u == other.u;\n"
    "    }\n"
    "    bool operator!=(const ValueKey& other) const { return !(*this == other); }\n\n"
    "    unsigned hash() const",
))
sites.append((
    "Source/JavaScriptCore/bytecode/InlineCacheCompiler.h",
    "    bool operator==(const AccessGenerationResult& other) const\n"
    "    {\n"
    "        return m_kind == other.m_kind && m_code == other.m_code;\n"
    "    }\n\n"
    "    explicit operator bool() const",
    "    bool operator==(const AccessGenerationResult& other) const\n"
    "    {\n"
    "        return m_kind == other.m_kind && m_code == other.m_code;\n"
    "    }\n"
    "    bool operator!=(const AccessGenerationResult& other) const { return !(*this == other); }\n\n"
    "    explicit operator bool() const",
))
sites.append((
    "Source/JavaScriptCore/jit/ICStats.h",
    "    bool operator==(const ICEvent& other) const\n"
    "    {\n"
    "        return m_kind == other.m_kind\n"
    "            && m_classInfo == other.m_classInfo\n"
    "            && m_propertyName == other.m_propertyName;\n"
    "    }\n"
    "    \n"
    "    bool operator<(const ICEvent& other) const;",
    "    bool operator==(const ICEvent& other) const\n"
    "    {\n"
    "        return m_kind == other.m_kind\n"
    "            && m_classInfo == other.m_classInfo\n"
    "            && m_propertyName == other.m_propertyName;\n"
    "    }\n"
    "    bool operator!=(const ICEvent& other) const { return !(*this == other); }\n"
    "    \n"
    "    bool operator<(const ICEvent& other) const;",
))
sites.append((
    "Source/JavaScriptCore/jit/JITAllocator.h",
    "    bool operator==(const JITAllocator& other) const\n"
    "    {\n"
    "        return m_kind == other.m_kind\n"
    "            && m_allocator == other.m_allocator;\n"
    "    }\n"
    "    \n"
    "    explicit operator bool() const",
    "    bool operator==(const JITAllocator& other) const\n"
    "    {\n"
    "        return m_kind == other.m_kind\n"
    "            && m_allocator == other.m_allocator;\n"
    "    }\n"
    "    bool operator!=(const JITAllocator& other) const { return !(*this == other); }\n"
    "    \n"
    "    explicit operator bool() const",
))
sites.append((
    "Source/JavaScriptCore/runtime/PrototypeKey.h",
    "    bool operator==(const PrototypeKey& other) const\n"
    "    {\n"
    "        return m_prototype == other.m_prototype\n"
    "            && m_executable == other.m_executable\n"
    "            && m_inlineCapacity == other.m_inlineCapacity\n"
    "            && m_classInfo == other.m_classInfo;\n"
    "    }\n"
    "    \n"
    "    explicit operator bool() const { return *this != PrototypeKey(); }",
    "    bool operator==(const PrototypeKey& other) const\n"
    "    {\n"
    "        return m_prototype == other.m_prototype\n"
    "            && m_executable == other.m_executable\n"
    "            && m_inlineCapacity == other.m_inlineCapacity\n"
    "            && m_classInfo == other.m_classInfo;\n"
    "    }\n"
    "    bool operator!=(const PrototypeKey& other) const { return !(*this == other); }\n"
    "    \n"
    "    explicit operator bool() const { return *this != PrototypeKey(); }",
))
sites.append((
    "Source/JavaScriptCore/runtime/PageCount.h",
    "    bool operator==(const PageCount& other) const { return m_pageCount == other.m_pageCount; }\n"
    "    PageCount operator+(const PageCount& other) const",
    "    bool operator==(const PageCount& other) const { return m_pageCount == other.m_pageCount; }\n"
    "    bool operator!=(const PageCount& other) const { return !(*this == other); }\n"
    "    PageCount operator+(const PageCount& other) const",
))
sites.append((
    "Source/JavaScriptCore/runtime/CacheableIdentifier.h",
    "    bool operator==(const CacheableIdentifier&) const;\n"
    "    bool operator==(const Identifier&) const;\n\n"
    "    static inline bool isCacheableIdentifierCell(JSCell*);",
    "    bool operator==(const CacheableIdentifier&) const;\n"
    "    bool operator!=(const CacheableIdentifier&) const;\n"
    "    bool operator==(const Identifier&) const;\n"
    "    bool operator!=(const Identifier&) const;\n\n"
    "    static inline bool isCacheableIdentifierCell(JSCell*);",
))
sites.append((
    "Source/JavaScriptCore/runtime/CacheableIdentifierInlines.h",
    "inline bool CacheableIdentifier::operator==(const CacheableIdentifier& other) const\n"
    "{\n"
    "    return uid() == other.uid();\n"
    "}\n\n"
    "inline bool CacheableIdentifier::operator==(const Identifier& other) const",
    "inline bool CacheableIdentifier::operator==(const CacheableIdentifier& other) const\n"
    "{\n"
    "    return uid() == other.uid();\n"
    "}\n\n"
    "inline bool CacheableIdentifier::operator!=(const CacheableIdentifier& other) const { return !(*this == other); }\n\n"
    "inline bool CacheableIdentifier::operator==(const Identifier& other) const",
))
sites.append((
    "Source/JavaScriptCore/runtime/CacheableIdentifierInlines.h",
    "inline bool CacheableIdentifier::operator==(const Identifier& other) const\n"
    "{\n"
    "    return uid() == other.impl();\n"
    "}\n\n"
    "} // namespace JSC",
    "inline bool CacheableIdentifier::operator==(const Identifier& other) const\n"
    "{\n"
    "    return uid() == other.impl();\n"
    "}\n\n"
    "inline bool CacheableIdentifier::operator!=(const Identifier& other) const { return !(*this == other); }\n\n"
    "} // namespace JSC",
))
sites.append((
    "Source/JavaScriptCore/runtime/Identifier.h",
    "    friend bool operator==(const Identifier&, const Identifier&);\n"
    "    friend bool operator==(const Identifier&, const LChar*);\n"
    "    friend bool operator==(const Identifier&, const char*);",
    "    friend bool operator==(const Identifier&, const Identifier&);\n"
    "    friend bool operator!=(const Identifier&, const Identifier&);\n"
    "    friend bool operator==(const Identifier&, const LChar*);\n"
    "    friend bool operator!=(const Identifier&, const LChar*);\n"
    "    friend bool operator==(const Identifier&, const char*);\n"
    "    friend bool operator!=(const Identifier&, const char*);",
))
sites.append((
    "Source/JavaScriptCore/runtime/Identifier.h",
    "inline bool operator==(const Identifier& a, const Identifier& b)\n"
    "{\n"
    "    return Identifier::equal(a, b);\n"
    "}\n\n"
    "inline bool operator==(const Identifier& a, const LChar* b)\n"
    "{\n"
    "    return Identifier::equal(a, b);\n"
    "}\n\n"
    "inline bool operator==(const Identifier& a, const char* b)\n"
    "{\n"
    "    return Identifier::equal(a, reinterpret_cast<const LChar*>(b));\n"
    "}",
    "inline bool operator==(const Identifier& a, const Identifier& b)\n"
    "{\n"
    "    return Identifier::equal(a, b);\n"
    "}\n\n"
    "inline bool operator!=(const Identifier& a, const Identifier& b) { return !(a == b); }\n\n"
    "inline bool operator==(const Identifier& a, const LChar* b)\n"
    "{\n"
    "    return Identifier::equal(a, b);\n"
    "}\n\n"
    "inline bool operator!=(const Identifier& a, const LChar* b) { return !(a == b); }\n\n"
    "inline bool operator==(const Identifier& a, const char* b)\n"
    "{\n"
    "    return Identifier::equal(a, reinterpret_cast<const LChar*>(b));\n"
    "}\n\n"
    "inline bool operator!=(const Identifier& a, const char* b) { return !(a == b); }",
))
sites.append((
    "Source/JavaScriptCore/runtime/PropertyName.h",
    "inline bool operator==(PropertyName a, const Identifier& b)\n"
    "{\n"
    "    return a.uid() == b.impl();\n"
    "}\n\n"
    "inline bool operator==(const Identifier& a, PropertyName b)\n"
    "{\n"
    "    return a.impl() == b.uid();\n"
    "}\n\n"
    "inline bool operator==(PropertyName a, PropertyName b)\n"
    "{\n"
    "    return a.uid() == b.uid();\n"
    "}\n\n"
    "inline bool operator==(PropertyName a, const char* b)\n"
    "{\n"
    "    return equal(a.uid(), b);\n"
    "}",
    "inline bool operator==(PropertyName a, const Identifier& b)\n"
    "{\n"
    "    return a.uid() == b.impl();\n"
    "}\n\n"
    "inline bool operator!=(PropertyName a, const Identifier& b) { return !(a == b); }\n\n"
    "inline bool operator==(const Identifier& a, PropertyName b)\n"
    "{\n"
    "    return a.impl() == b.uid();\n"
    "}\n\n"
    "inline bool operator!=(const Identifier& a, PropertyName b) { return !(a == b); }\n\n"
    "inline bool operator==(PropertyName a, PropertyName b)\n"
    "{\n"
    "    return a.uid() == b.uid();\n"
    "}\n\n"
    "inline bool operator!=(PropertyName a, PropertyName b) { return !(a == b); }\n\n"
    "inline bool operator==(PropertyName a, const char* b)\n"
    "{\n"
    "    return equal(a.uid(), b);\n"
    "}\n\n"
    "inline bool operator!=(PropertyName a, const char* b) { return !(a == b); }",
))
sites.append((
    "Source/JavaScriptCore/runtime/ISO8601.h",
    "    friend bool operator==(PlainTime lhs, PlainTime rhs)\n"
    "    {\n"
    "        return lhs.hour() == rhs.hour()\n"
    "            && lhs.minute() == rhs.minute()\n"
    "            && lhs.second() == rhs.second()\n"
    "            && lhs.millisecond() == rhs.millisecond()\n"
    "            && lhs.microsecond() == rhs.microsecond()\n"
    "            && lhs.nanosecond() == rhs.nanosecond();\n"
    "    }\n\n"
    "private:",
    "    friend bool operator==(PlainTime lhs, PlainTime rhs)\n"
    "    {\n"
    "        return lhs.hour() == rhs.hour()\n"
    "            && lhs.minute() == rhs.minute()\n"
    "            && lhs.second() == rhs.second()\n"
    "            && lhs.millisecond() == rhs.millisecond()\n"
    "            && lhs.microsecond() == rhs.microsecond()\n"
    "            && lhs.nanosecond() == rhs.nanosecond();\n"
    "    }\n"
    "    friend bool operator!=(PlainTime lhs, PlainTime rhs) { return !(lhs == rhs); }\n\n"
    "private:",
))
sites.append((
    "Source/JavaScriptCore/runtime/ISO8601.h",
    "    friend bool operator==(PlainDate lhs, PlainDate rhs)\n"
    "    {\n"
    "        return lhs.year() == rhs.year()\n"
    "            && lhs.month() == rhs.month()\n"
    "            && lhs.day() == rhs.day();\n"
    "    }\n\n"
    "    int32_t year() const { return m_year; }",
    "    friend bool operator==(PlainDate lhs, PlainDate rhs)\n"
    "    {\n"
    "        return lhs.year() == rhs.year()\n"
    "            && lhs.month() == rhs.month()\n"
    "            && lhs.day() == rhs.day();\n"
    "    }\n"
    "    friend bool operator!=(PlainDate lhs, PlainDate rhs) { return !(lhs == rhs); }\n\n"
    "    int32_t year() const { return m_year; }",
))
sites.append((
    "Source/JavaScriptCore/parser/Nodes.h",
    "        bool operator==(const FunctionMetadataNode&) const;\n\n"
    "    public:",
    "        bool operator==(const FunctionMetadataNode&) const;\n"
    "        bool operator!=(const FunctionMetadataNode& other) const { return !(*this == other); }\n\n"
    "    public:",
))
sites.append((
    "Source/JavaScriptCore/bytecode/InstructionStream.h",
    "        bool operator==(const BaseRef<InstructionBuffer>& other) const\n"
    "        {\n"
    "            return &m_instructions == &other.m_instructions && m_index == other.m_index;\n"
    "        }\n\n"
    "        BaseRef next() const",
    "        bool operator==(const BaseRef<InstructionBuffer>& other) const\n"
    "        {\n"
    "            return &m_instructions == &other.m_instructions && m_index == other.m_index;\n"
    "        }\n"
    "        bool operator!=(const BaseRef<InstructionBuffer>& other) const { return !(*this == other); }\n\n"
    "        BaseRef next() const",
))
sites.append((
    "Source/JavaScriptCore/debugger/DebuggerScope.h",
    "        bool operator==(const iterator& other) const { return m_node == other.m_node; }\n\n"
    "    private:",
    "        bool operator==(const iterator& other) const { return m_node == other.m_node; }\n"
    "        bool operator!=(const iterator& other) const { return !(*this == other); }\n\n"
    "    private:",
))
sites.append((
    "Source/JavaScriptCore/bytecode/BytecodeIndex.h",
    "    bool operator ==(const BytecodeIndex& other) const { return asBits() == other.asBits(); }\n\n"
    "    bool operator <(const BytecodeIndex& other) const { return asBits() < other.asBits(); }",
    "    bool operator ==(const BytecodeIndex& other) const { return asBits() == other.asBits(); }\n"
    "    bool operator !=(const BytecodeIndex& other) const { return !(*this == other); }\n\n"
    "    bool operator <(const BytecodeIndex& other) const { return asBits() < other.asBits(); }",
))
sites.append((
    "Source/JavaScriptCore/bytecode/CallVariant.h",
    "    bool operator==(const CallVariant& other) const\n"
    "    {\n"
    "        return m_callee == other.m_callee;\n"
    "    }\n"
    "    \n"
    "    bool operator<(const CallVariant& other) const",
    "    bool operator==(const CallVariant& other) const\n"
    "    {\n"
    "        return m_callee == other.m_callee;\n"
    "    }\n"
    "    bool operator!=(const CallVariant& other) const { return !(*this == other); }\n"
    "    \n"
    "    bool operator<(const CallVariant& other) const",
))
sites.append((
    "Source/JavaScriptCore/runtime/GenericOffset.h",
    "    bool operator==(const GenericOffset& other) const\n"
    "    {\n"
    "        return m_offset == other.m_offset;\n"
    "    }\n"
    "    bool operator<(const GenericOffset& other) const",
    "    bool operator==(const GenericOffset& other) const\n"
    "    {\n"
    "        return m_offset == other.m_offset;\n"
    "    }\n"
    "    bool operator!=(const GenericOffset& other) const { return !(*this == other); }\n"
    "    bool operator<(const GenericOffset& other) const",
))
sites.append((
    "Source/JavaScriptCore/runtime/DOMAnnotation.h",
    "inline bool operator==(const DOMAttributeAnnotation& left, const DOMAttributeAnnotation& right)\n"
    "{\n"
    "    return left.classInfo == right.classInfo && left.domJIT == right.domJIT;\n"
    "}\n\n"
    "} // namespace JSC",
    "inline bool operator==(const DOMAttributeAnnotation& left, const DOMAttributeAnnotation& right)\n"
    "{\n"
    "    return left.classInfo == right.classInfo && left.domJIT == right.domJIT;\n"
    "}\n\n"
    "inline bool operator!=(const DOMAttributeAnnotation& left, const DOMAttributeAnnotation& right) { return !(left == right); }\n\n"
    "} // namespace JSC",
))
sites.append((
    "Source/JavaScriptCore/runtime/StructureID.h",
    "    explicit operator bool() const { return !!m_bits; }\n"
    "    bool operator==(StructureID const& other) const  { return m_bits == other.m_bits; }\n"
    "    constexpr uint32_t bits() const { return m_bits; }",
    "    explicit operator bool() const { return !!m_bits; }\n"
    "    bool operator==(StructureID const& other) const  { return m_bits == other.m_bits; }\n"
    "    bool operator!=(StructureID const& other) const  { return !(*this == other); }\n"
    "    constexpr uint32_t bits() const { return m_bits; }",
))
sites.append((
    "Source/JavaScriptCore/runtime/Lookup.h",
    "        bool operator==(const ConstIterator& other) const\n"
    "        {\n"
    "            ASSERT(m_table == other.m_table);\n"
    "            return m_position == other.m_position;\n"
    "        }\n\n"
    "        ConstIterator& operator++()",
    "        bool operator==(const ConstIterator& other) const\n"
    "        {\n"
    "            ASSERT(m_table == other.m_table);\n"
    "            return m_position == other.m_position;\n"
    "        }\n"
    "        bool operator!=(const ConstIterator& other) const { return !(*this == other); }\n\n"
    "        ConstIterator& operator++()",
))
sites.append((
    "Source/JavaScriptCore/llint/LowLevelInterpreter.cpp",
    "    UNUSED_VARIABLE(t3);\n"
    "    UNUSED_VARIABLE(t5);\n"
    "    UNUSED_VARIABLE(t6);\n"
    "    UNUSED_VARIABLE(t7);\n\n"
    "    struct StackPointerScope {",
    "    UNUSED_VARIABLE(t3);\n"
    "    UNUSED_VARIABLE(t5);\n\n"
    "    struct StackPointerScope {",
))
sites.append((
    "Source/JavaScriptCore/profiler/ProfilerUID.h",
    "    bool operator==(const UID& other) const\n"
    "    {\n"
    "        return m_uid == other.m_uid;\n"
    "    }\n"
    "    \n"
    "    explicit operator bool() const",
    "    bool operator==(const UID& other) const\n"
    "    {\n"
    "        return m_uid == other.m_uid;\n"
    "    }\n"
    "    bool operator!=(const UID& other) const { return !(*this == other); }\n"
    "    \n"
    "    explicit operator bool() const",
))
sites.append((
    "Source/JavaScriptCore/profiler/ProfilerOrigin.h",
    "    bool operator==(const Origin&) const;\n"
    "    unsigned hash() const;",
    "    bool operator==(const Origin&) const;\n"
    "    bool operator!=(const Origin& other) const { return !(*this == other); }\n"
    "    unsigned hash() const;",
))
sites.append((
    "Source/JavaScriptCore/runtime/Options.cpp",
    "        bool operator==(const Option&) const;\n\n"
    "        const char* name() const",
    "        bool operator==(const Option&) const;\n"
    "        bool operator!=(const Option& other) const { return !(*this == other); }\n\n"
    "        const char* name() const",
))
sites.append((
    "Source/JavaScriptCore/parser/SourceCodeKey.h",
    "    bool operator==(const SourceCodeKey& other) const\n"
    "    {\n"
    "        return m_hash == other.m_hash\n"
    "            && length() == other.length()\n"
    "            && m_flags == other.m_flags\n"
    "            && m_functionConstructorParametersEndPosition == other.m_functionConstructorParametersEndPosition\n"
    "            && m_name == other.m_name\n"
    "            && host() == other.host()\n"
    "            && string() == other.string();\n"
    "    }\n\n"
    "    struct Hash {",
    "    bool operator==(const SourceCodeKey& other) const\n"
    "    {\n"
    "        return m_hash == other.m_hash\n"
    "            && length() == other.length()\n"
    "            && m_flags == other.m_flags\n"
    "            && m_functionConstructorParametersEndPosition == other.m_functionConstructorParametersEndPosition\n"
    "            && m_name == other.m_name\n"
    "            && host() == other.host()\n"
    "            && string() == other.string();\n"
    "    }\n"
    "    bool operator!=(const SourceCodeKey& other) const { return !(*this == other); }\n\n"
    "    struct Hash {",
))

sites.append((
    "Source/WTF/wtf/OptionSet.h",
    "        bool operator==(const Iterator& other) const { return m_value == other.m_value; }\n\n"
    "    private:",
    "        bool operator==(const Iterator& other) const { return m_value == other.m_value; }\n"
    "        bool operator!=(const Iterator& other) const { return !(*this == other); }\n\n"
    "    private:",
))
sites.append((
    "Source/WTF/wtf/OptionSet.h",
    "    constexpr friend bool operator==(OptionSet lhs, OptionSet rhs)\n"
    "    {\n"
    "        return lhs.m_storage == rhs.m_storage;\n"
    "    }\n\n"
    "    constexpr friend OptionSet operator|(OptionSet lhs, OptionSet rhs)",
    "    constexpr friend bool operator==(OptionSet lhs, OptionSet rhs)\n"
    "    {\n"
    "        return lhs.m_storage == rhs.m_storage;\n"
    "    }\n"
    "    constexpr friend bool operator!=(OptionSet lhs, OptionSet rhs) { return !(lhs == rhs); }\n\n"
    "    constexpr friend OptionSet operator|(OptionSet lhs, OptionSet rhs)",
))

sites.append((
    "Source/WTF/wtf/SentinelLinkedList.h",
    "        bool operator==(const BaseIterator& other) const\n"
    "        {\n"
    "            return m_node == other.m_node;\n"
    "        }\n\n"
    "    private:",
    "        bool operator==(const BaseIterator& other) const\n"
    "        {\n"
    "            return m_node == other.m_node;\n"
    "        }\n"
    "        bool operator!=(const BaseIterator& other) const { return !(*this == other); }\n\n"
    "    private:",
))

sites.append((
    "Source/WTF/wtf/Deque.h",
    "    T* operator->() const { return Base::after(); }\n\n"
    "    bool operator==(const Iterator& other) const { return Base::isEqual(other); }\n\n"
    "    Iterator& operator++() { Base::increment(); return *this; }",
    "    T* operator->() const { return Base::after(); }\n\n"
    "    bool operator==(const Iterator& other) const { return Base::isEqual(other); }\n"
    "    bool operator!=(const Iterator& other) const { return !(*this == other); }\n\n"
    "    Iterator& operator++() { Base::increment(); return *this; }",
))
sites.append((
    "Source/WTF/wtf/Deque.h",
    "    const T* operator->() const { return Base::after(); }\n\n"
    "    bool operator==(const Iterator& other) const { return Base::isEqual(other); }\n\n"
    "    Iterator& operator++() { Base::increment(); return *this; }",
    "    const T* operator->() const { return Base::after(); }\n\n"
    "    bool operator==(const Iterator& other) const { return Base::isEqual(other); }\n"
    "    bool operator!=(const Iterator& other) const { return !(*this == other); }\n\n"
    "    Iterator& operator++() { Base::increment(); return *this; }",
))
sites.append((
    "Source/WTF/wtf/fast_float/float_common.h",
    "struct adjusted_mantissa {\n"
    "  uint64_t mantissa{0};\n"
    "  int32_t power2{0}; // a negative value indicates an invalid result\n"
    "  adjusted_mantissa() = default;\n"
    "  bool operator==(const adjusted_mantissa &o) const {\n"
    "    return mantissa == o.mantissa && power2 == o.power2;\n"
    "  }\n"
    "};",
    "struct adjusted_mantissa {\n"
    "  uint64_t mantissa{0};\n"
    "  int32_t power2{0}; // a negative value indicates an invalid result\n"
    "  adjusted_mantissa() = default;\n"
    "  bool operator==(const adjusted_mantissa &o) const {\n"
    "    return mantissa == o.mantissa && power2 == o.power2;\n"
    "  }\n"
    "  bool operator!=(const adjusted_mantissa &o) const { return !(*this == o); }\n"
    "};",
))

sites.append((
    "Source/WTF/wtf/HashTable.h",
    "        // Comparison.\n"
    "        bool operator==(const const_iterator& other) const\n"
    "        {\n"
    "            checkValidity(other);\n"
    "            return m_position == other.m_position;\n"
    "        }\n"
    "        bool operator==(const iterator& other) const\n"
    "        {\n"
    "            return *this == static_cast<const_iterator>(other);\n"
    "        }",
    "        // Comparison.\n"
    "        bool operator==(const const_iterator& other) const\n"
    "        {\n"
    "            checkValidity(other);\n"
    "            return m_position == other.m_position;\n"
    "        }\n"
    "        bool operator!=(const const_iterator& other) const { return !(*this == other); }\n"
    "        bool operator==(const iterator& other) const\n"
    "        {\n"
    "            return *this == static_cast<const_iterator>(other);\n"
    "        }\n"
    "        bool operator!=(const iterator& other) const { return !(*this == other); }",
))
sites.append((
    "Source/WTF/wtf/HashTable.h",
    "        // Comparison.\n"
    "        bool operator==(const iterator& other) const { return m_iterator == other.m_iterator; }\n"
    "        bool operator==(const const_iterator& other) const { return m_iterator == other; }\n\n"
    "        operator const_iterator() const { return m_iterator; }",
    "        // Comparison.\n"
    "        bool operator==(const iterator& other) const { return m_iterator == other.m_iterator; }\n"
    "        bool operator!=(const iterator& other) const { return !(*this == other); }\n"
    "        bool operator==(const const_iterator& other) const { return m_iterator == other; }\n"
    "        bool operator!=(const const_iterator& other) const { return !(*this == other); }\n\n"
    "        operator const_iterator() const { return m_iterator; }",
))

sites.append((
    "Source/WTF/wtf/HashTable.h",
    "    template<typename T, typename U>\n"
    "    inline bool operator==(const HashTableConstIteratorAdapter<T, U>& a, const HashTableConstIteratorAdapter<T, U>& b)\n"
    "    {\n"
    "        return a.m_impl == b.m_impl;\n"
    "    }\n\n"
    "    template<typename T, typename U>\n"
    "    inline bool operator==(const HashTableIteratorAdapter<T, U>& a, const HashTableIteratorAdapter<T, U>& b)\n"
    "    {\n"
    "        return a.m_impl == b.m_impl;\n"
    "    }\n\n"
    "    template<typename T, typename U>\n"
    "    inline bool operator==(const HashTableConstIteratorAdapter<T, U>& a, const HashTableIteratorAdapter<T, U>& b)\n"
    "    {\n"
    "        return a.m_impl == b.m_impl;\n"
    "    }\n\n"
    "    template<typename T, typename U>\n"
    "    inline bool operator==(const HashTableIteratorAdapter<T, U>& a, const HashTableConstIteratorAdapter<T, U>& b)\n"
    "    {\n"
    "        return a.m_impl == b.m_impl;\n"
    "    }",
    "    template<typename T, typename U>\n"
    "    inline bool operator==(const HashTableConstIteratorAdapter<T, U>& a, const HashTableConstIteratorAdapter<T, U>& b)\n"
    "    {\n"
    "        return a.m_impl == b.m_impl;\n"
    "    }\n"
    "    template<typename T, typename U>\n"
    "    inline bool operator!=(const HashTableConstIteratorAdapter<T, U>& a, const HashTableConstIteratorAdapter<T, U>& b) { return !(a == b); }\n\n"
    "    template<typename T, typename U>\n"
    "    inline bool operator==(const HashTableIteratorAdapter<T, U>& a, const HashTableIteratorAdapter<T, U>& b)\n"
    "    {\n"
    "        return a.m_impl == b.m_impl;\n"
    "    }\n"
    "    template<typename T, typename U>\n"
    "    inline bool operator!=(const HashTableIteratorAdapter<T, U>& a, const HashTableIteratorAdapter<T, U>& b) { return !(a == b); }\n\n"
    "    template<typename T, typename U>\n"
    "    inline bool operator==(const HashTableConstIteratorAdapter<T, U>& a, const HashTableIteratorAdapter<T, U>& b)\n"
    "    {\n"
    "        return a.m_impl == b.m_impl;\n"
    "    }\n"
    "    template<typename T, typename U>\n"
    "    inline bool operator!=(const HashTableConstIteratorAdapter<T, U>& a, const HashTableIteratorAdapter<T, U>& b) { return !(a == b); }\n\n"
    "    template<typename T, typename U>\n"
    "    inline bool operator==(const HashTableIteratorAdapter<T, U>& a, const HashTableConstIteratorAdapter<T, U>& b)\n"
    "    {\n"
    "        return a.m_impl == b.m_impl;\n"
    "    }\n"
    "    template<typename T, typename U>\n"
    "    inline bool operator!=(const HashTableIteratorAdapter<T, U>& a, const HashTableConstIteratorAdapter<T, U>& b) { return !(a == b); }",
))

sites.append((
    "Source/WTF/wtf/HashIterators.h",
    "        HashTableConstIteratorAdapter& operator++() { ++m_impl; return *this; }\n"
    "        // postfix ++ intentionally omitted\n\n"
    "        Keys keys() { return Keys(*this); }",
    "        HashTableConstIteratorAdapter& operator++() { ++m_impl; return *this; }\n"
    "        // postfix ++ intentionally omitted\n\n"
    "        bool operator==(const HashTableConstIteratorAdapter& other) const { return m_impl == other.m_impl; }\n"
    "        bool operator!=(const HashTableConstIteratorAdapter& other) const { return !(*this == other); }\n\n"
    "        Keys keys() { return Keys(*this); }",
))
sites.append((
    "Source/WTF/wtf/HashIterators.h",
    "        HashTableIteratorAdapter& operator++() { ++m_impl; return *this; }\n"
    "        // postfix ++ intentionally omitted\n\n"
    "        operator HashTableConstIteratorAdapter<HashTableType, ValueType>() {",
    "        HashTableIteratorAdapter& operator++() { ++m_impl; return *this; }\n"
    "        // postfix ++ intentionally omitted\n\n"
    "        bool operator==(const HashTableIteratorAdapter& other) const { return m_impl == other.m_impl; }\n"
    "        bool operator!=(const HashTableIteratorAdapter& other) const { return !(*this == other); }\n\n"
    "        operator HashTableConstIteratorAdapter<HashTableType, ValueType>() {",
))
sites.append((
    "Source/WTF/wtf/HashIterators.h",
    "    template<typename T, typename U, typename V>\n"
    "        inline bool operator==(const HashTableConstKeysIterator<T, U, V>& a, const HashTableConstKeysIterator<T, U, V>& b)\n"
    "    {\n"
    "        return a.m_impl == b.m_impl;\n"
    "    }\n\n"
    "    template<typename T, typename U, typename V>\n"
    "        inline bool operator==(const HashTableConstValuesIterator<T, U, V>& a, const HashTableConstValuesIterator<T, U, V>& b)\n"
    "    {\n"
    "        return a.m_impl == b.m_impl;\n"
    "    }\n\n"
    "    template<typename T, typename U, typename V>\n"
    "        inline bool operator==(const HashTableKeysIterator<T, U, V>& a, const HashTableKeysIterator<T, U, V>& b)\n"
    "    {\n"
    "        return a.m_impl == b.m_impl;\n"
    "    }\n\n"
    "    template<typename T, typename U, typename V>\n"
    "        inline bool operator==(const HashTableValuesIterator<T, U, V>& a, const HashTableValuesIterator<T, U, V>& b)\n"
    "    {\n"
    "        return a.m_impl == b.m_impl;\n"
    "    }",
    "    template<typename T, typename U, typename V>\n"
    "        inline bool operator==(const HashTableConstKeysIterator<T, U, V>& a, const HashTableConstKeysIterator<T, U, V>& b)\n"
    "    {\n"
    "        return a.m_impl == b.m_impl;\n"
    "    }\n"
    "    template<typename T, typename U, typename V>\n"
    "        inline bool operator!=(const HashTableConstKeysIterator<T, U, V>& a, const HashTableConstKeysIterator<T, U, V>& b) { return !(a == b); }\n\n"
    "    template<typename T, typename U, typename V>\n"
    "        inline bool operator==(const HashTableConstValuesIterator<T, U, V>& a, const HashTableConstValuesIterator<T, U, V>& b)\n"
    "    {\n"
    "        return a.m_impl == b.m_impl;\n"
    "    }\n"
    "    template<typename T, typename U, typename V>\n"
    "        inline bool operator!=(const HashTableConstValuesIterator<T, U, V>& a, const HashTableConstValuesIterator<T, U, V>& b) { return !(a == b); }\n\n"
    "    template<typename T, typename U, typename V>\n"
    "        inline bool operator==(const HashTableKeysIterator<T, U, V>& a, const HashTableKeysIterator<T, U, V>& b)\n"
    "    {\n"
    "        return a.m_impl == b.m_impl;\n"
    "    }\n"
    "    template<typename T, typename U, typename V>\n"
    "        inline bool operator!=(const HashTableKeysIterator<T, U, V>& a, const HashTableKeysIterator<T, U, V>& b) { return !(a == b); }\n\n"
    "    template<typename T, typename U, typename V>\n"
    "        inline bool operator==(const HashTableValuesIterator<T, U, V>& a, const HashTableValuesIterator<T, U, V>& b)\n"
    "    {\n"
    "        return a.m_impl == b.m_impl;\n"
    "    }\n"
    "    template<typename T, typename U, typename V>\n"
    "        inline bool operator!=(const HashTableValuesIterator<T, U, V>& a, const HashTableValuesIterator<T, U, V>& b) { return !(a == b); }",
))
sites.append((
    "Source/WTF/wtf/URL.h",
    "inline bool operator==(const String& a, const URL& b)\n"
    "{\n"
    "    return a == b.string();\n"
    "}\n\n"
    "inline URL::URL(HashTableDeletedValueType)",
    "inline bool operator==(const String& a, const URL& b)\n"
    "{\n"
    "    return a == b.string();\n"
    "}\n"
    "inline bool operator!=(const URL& a, const URL& b) { return !(a == b); }\n"
    "inline bool operator!=(const URL& a, const String& b) { return !(a == b); }\n"
    "inline bool operator!=(const String& a, const URL& b) { return !(a == b); }\n\n"
    "inline URL::URL(HashTableDeletedValueType)",
))

applied = 0
skipped = 0
failed = []

jsc_js_value_path = root / "Source/JavaScriptCore/runtime/JSCJSValue.h"
jsc_js_value_clean = (
    "inline bool operator==(const JSValue a, const JSCell* b) { return a == JSValue(b); }\n"
    "inline bool operator==(const JSCell* a, const JSValue b) { return JSValue(a) == b; }\n\n"
    "bool isThisValueAltered(const PutPropertySlot&, JSObject* baseObject);"
)
jsc_js_value_partial = (
    "inline bool operator==(const JSValue a, const JSCell* b) { return a == JSValue(b); }\n"
    "inline bool operator!=(const JSValue a, const JSCell* b) { return !(a == b); }\n"
    "inline bool operator==(const JSCell* a, const JSValue b) { return JSValue(a) == b; }\n"
    "inline bool operator!=(const JSCell* a, const JSValue b) { return !(a == b); }\n\n"
    "bool isThisValueAltered(const PutPropertySlot&, JSObject* baseObject);"
)
jsc_js_value_final = (
    "inline bool operator==(const JSValue a, const JSCell* b) { return a == JSValue(b); }\n"
    "inline bool operator!=(const JSValue a, const JSCell* b) { return !(a == b); }\n"
    "inline bool operator==(const JSCell* a, const JSValue b) { return JSValue(a) == b; }\n"
    "inline bool operator!=(const JSCell* a, const JSValue b) { return !(a == b); }\n"
    "inline bool operator!=(const JSValue a, const JSValue b) { return !(a == b); }\n\n"
    "bool isThisValueAltered(const PutPropertySlot&, JSObject* baseObject);"
)
if not jsc_js_value_path.is_file():
    failed.append("missing file: Source/JavaScriptCore/runtime/JSCJSValue.h")
else:
    text = jsc_js_value_path.read_text()
    if jsc_js_value_final in text:
        skipped += 1
    elif jsc_js_value_partial in text:
        jsc_js_value_path.write_text(text.replace(jsc_js_value_partial, jsc_js_value_final, 1))
        applied += 1
    elif jsc_js_value_clean in text:
        jsc_js_value_path.write_text(text.replace(jsc_js_value_clean, jsc_js_value_final, 1))
        applied += 1
    else:
        failed.append("anchor drift: Source/JavaScriptCore/runtime/JSCJSValue.h: JSValue comparison block")

list_hash_set_path = root / "Source/WTF/wtf/ListHashSet.h"
list_hash_set_iter_anchor = (
    "    // Comparison.\n"
    "    bool operator==(const iterator& other) const { return m_iterator == other.m_iterator; }\n"
)
list_hash_set_iter_ne = "    bool operator!=(const iterator& other) const { return !(*this == other); }\n"
if not list_hash_set_path.is_file():
    failed.append("missing file: Source/WTF/wtf/ListHashSet.h")
else:
    text = list_hash_set_path.read_text()
    pattern = re.compile(re.escape(list_hash_set_iter_anchor) + f"(?:{re.escape(list_hash_set_iter_ne)})*")
    replacement = list_hash_set_iter_anchor + list_hash_set_iter_ne
    new_text, count = pattern.subn(replacement, text, count=1)
    if count:
        if new_text == text:
            skipped += 1
        else:
            list_hash_set_path.write_text(new_text)
            applied += 1
    else:
        failed.append("anchor drift: Source/WTF/wtf/ListHashSet.h: ListHashSetIterator comparison block")

vector_path = root / "Source/WTF/wtf/Vector.h"
vector_ne = (
    "template<typename T, size_t inlineCapacityA, typename OverflowHandlerA, size_t minCapacityA, typename MallocA, size_t inlineCapacityB, typename OverflowHandlerB, size_t minCapacityB, typename MallocB>\n"
    "bool operator!=(const Vector<T, inlineCapacityA, OverflowHandlerA, minCapacityA, MallocA>& a, const Vector<T, inlineCapacityB, OverflowHandlerB, minCapacityB, MallocB>& b)\n"
    "{\n"
    "    return !(a == b);\n"
    "}\n"
)
if not vector_path.is_file():
    failed.append("missing file: Source/WTF/wtf/Vector.h")
else:
    text = vector_path.read_text()
    duplicate = vector_ne + "\n" + vector_ne
    if duplicate in text:
        while duplicate in text:
            text = text.replace(duplicate, vector_ne, 1)
        vector_path.write_text(text)
        applied += 1

duplicate_operator_lines = [
    ("Source/WebCore/platform/graphics/IntPoint.h", "inline bool operator!=(const IntPoint& a, const IntPoint& b) { return !(a == b); }\n"),
    ("Source/WebCore/platform/graphics/IntSize.h", "constexpr bool operator!=(const IntSize& a, const IntSize& b) { return !(a == b); }\n"),
    ("Source/WebCore/platform/graphics/IntRect.h", "inline bool operator!=(const IntRect& a, const IntRect& b) { return !(a == b); }\n"),
    ("Source/WebCore/platform/graphics/FloatPoint.h", "inline bool operator!=(const FloatPoint& a, const FloatPoint& b) { return !(a == b); }\n"),
    ("Source/WebCore/platform/graphics/FloatSize.h", "inline bool operator!=(const FloatSize& a, const FloatSize& b) { return !(a == b); }\n"),
    ("Source/WebCore/platform/graphics/FloatRect.h", "inline bool operator!=(const FloatRect& a, const FloatRect& b) { return !(a == b); }\n"),
    ("Source/WebCore/platform/graphics/Color.h", "inline bool operator!=(const Color& a, const Color& b) { return !(a == b); }\n"),
]
for rel, line in duplicate_operator_lines:
    path = root / rel
    if not path.is_file():
        failed.append(f"missing file: {rel}")
        continue
    text = path.read_text()
    pattern = re.compile(f"(?:{re.escape(line)}){{2,}}")
    new_text, count = pattern.subn(line, text)
    if count:
        path.write_text(new_text)
        applied += 1

for rel, old, new in sites:
    path = root / rel
    if not path.is_file():
        failed.append(f"missing file: {rel}")
        continue
    text = path.read_text()
    if new in text:
        skipped += 1
    elif old in text:
        path.write_text(text.replace(old, new, 1))
        applied += 1
    else:
        failed.append(f"anchor drift: {rel}: {old.strip()}")

print(f"operator== expansion: {applied} applied, {skipped} already present")
if failed:
    for f in failed:
        print(f"BACKPORT ANCHOR FAILURE: {f}", file=sys.stderr)
    sys.exit(30)
PY

leftover=$(grep -rn --include='*.h' --include='*.cpp' 'operator==.*= default' \
  "${webkit_source}/Source/WTF" \
  "${webkit_source}/Source/JavaScriptCore" \
  "${webkit_source}/Source/WebCore" 2>/dev/null | grep -v 'RemoteLayerTree' || true)
if [[ -n "${leftover}" ]]; then
  echo "WARNING: unexpanded defaulted operator== remain (may be fine if not compiled):" >&2
  echo "${leftover}" >&2
fi

# GCC 9.3 does not synthesize operator!= from operator== (a C++20 rewrite added
# in GCC 10). WebKit 2.42.x relies on it for hundreds of class types, producing
# ~800 "no match for operator!=" errors across WebCore. Instead of patching every
# type, inject constrained operator!= templates into the WTF and WebCore
# namespaces via WebCore/config.h (included first by every WebCore TU). The
# templates are SFINAE-constrained to class types that have operator==, excluding
# std::optional/variant/pair/tuple so their own library operator!= keeps winning
# (their element comparisons still resolve to these templates via ADL).
webcore_config="${webkit_source}/Source/WebCore/config.h"
if [[ -f "${webcore_config}" ]] &&
    ! grep -q 'BB10BROWSER_QNX_GCC9_GENERIC_NOTEQUAL_V1' "${webcore_config}"; then
  echo "Injecting generic GCC9 operator!= templates into WebCore/config.h"
  cat >> "${webcore_config}" <<'NEQEOF'

// BB10BROWSER_QNX_GCC9_GENERIC_NOTEQUAL_V1
#if defined(__QNXNTO__)
#include <cstddef>
#include <optional>
#include <tuple>
#include <type_traits>
#include <utility>
#include <variant>
namespace WTF {
namespace BB10NotEqualDetail {
template<typename> struct IsStd : std::false_type { };
template<typename U> struct IsStd<std::optional<U>> : std::true_type { };
template<typename... U> struct IsStd<std::variant<U...>> : std::true_type { };
template<typename A, typename B> struct IsStd<std::pair<A, B>> : std::true_type { };
template<typename... U> struct IsStd<std::tuple<U...>> : std::true_type { };
template<typename T>
constexpr bool eligible = std::is_class<T>::value && !IsStd<T>::value;
}
template<typename T, typename = std::enable_if_t<BB10NotEqualDetail::eligible<T>>>
inline auto operator!=(const T& a, const T& b) -> decltype(static_cast<bool>(a == b)) { return !(a == b); }
template<typename T, typename = std::enable_if_t<BB10NotEqualDetail::eligible<T>>>
inline auto operator!=(const T& a, std::nullptr_t) -> decltype(static_cast<bool>(a == nullptr)) { return !(a == nullptr); }
}
namespace WebCore {
template<typename T, typename = std::enable_if_t<WTF::BB10NotEqualDetail::eligible<T>>>
inline auto operator!=(const T& a, const T& b) -> decltype(static_cast<bool>(a == b)) { return !(a == b); }
template<typename T, typename = std::enable_if_t<WTF::BB10NotEqualDetail::eligible<T>>>
inline auto operator!=(const T& a, std::nullptr_t) -> decltype(static_cast<bool>(a == nullptr)) { return !(a == nullptr); }
}
#endif
NEQEOF
fi

echo "GCC9 C++20 backport OK: ${webkit_source}"
