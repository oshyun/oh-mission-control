#!/bin/bash
# SwiftUIMacros 플러그인 빌드.
# CommandLineTools(macOS 27.2 SDK)에는 SwiftUI @State/@Binding이 매크로로 선언돼 있지만
# SwiftUIMacros 플러그인이 포함돼 있지 않다. 이 스크립트는 swift-syntax(604.0.0) 소스를
# 툴체인의 aliased 모듈 이름(Compiler* 프리픽스)으로 컴파일하고, 호스트 dylib에 링크해
# .build/macros-plugin/libSwiftUIMacros.dylib 를 만든다. Package.swift의
# -external-plugin-path 플래그가 이 디렉터리를 플러그인 검색 경로로 사용한다.
#
# 저장소 기준 상대경로만 사용한다. swift-syntax 소스가 없으면 SWIFT_SYNTAX_SOURCE로 지정
# 가능하며, 없으면 .build/swift-syntax-604에 클론한다.
set -e

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
HOST=/Library/Developer/CommandLineTools/usr/lib/swift/host
PLUGIN_DIR="$REPO/.build/macros-plugin"
SYNTAX_SRC="${SWIFT_SYNTAX_SOURCE:-$REPO/.build/swift-syntax-604/Sources}"

if [ ! -d "$SYNTAX_SRC" ]; then
  echo "cloning swift-syntax 604.0.0 ..."
  rm -rf "$(dirname "$SYNTAX_SRC")"
  git clone --depth 1 --branch 604.0.0 https://github.com/swiftlang/swift-syntax.git "$(dirname "$SYNTAX_SRC")"
fi

# 한 번 컴파일된 Compiler* 모듈은 재사용한다(빌드 소요 수 분).
BUILD_STAMP="$PLUGIN_DIR/.syntax-built"
if [ ! -f "$BUILD_STAMP" ]; then
  WORK="$PLUGIN_DIR/work"
  rm -rf "$WORK"
  mkdir -p "$WORK"

  MODULES="SwiftSyntax SwiftDiagnostics SwiftParser SwiftOperators SwiftBasicFormat SwiftParserDiagnostics SwiftSyntaxBuilder SwiftIfConfig SwiftSyntaxMacros SwiftSyntaxMacroExpansion SwiftCompilerPluginMessageHandling SwiftCompilerPlugin SwiftIDEUtils"
  ALL_MODULES="$MODULES SwiftSyntax509 SwiftSyntax510 SwiftSyntax600"

  for m in $MODULES; do
    echo "== $m"
    mkdir -p "$WORK/$m"
    ALIAS=()
    for mm in $ALL_MODULES; do [ "$mm" = "$m" ] || ALIAS+=(-module-alias "$mm=Compiler$mm"); done
    # SwiftSyntaxMacroExpansion의 internal import는 플러그인에서 접근해야 하므로 public으로 승격한다.
    SOURCES="$(find "$SYNTAX_SRC/$m" -name '*.swift' -not -path '*.docc*')"
    if [ "$m" = "SwiftSyntaxMacroExpansion" ]; then
      PATCHED="$(mktemp -d)/SwiftSyntaxMacroExpansion"
      mkdir -p "$PATCHED"
      find "$SYNTAX_SRC/$m" -name '*.swift' -not -path '*.docc*' -exec sh -c 'for f do sed "s/^internal import/public import/" "$f" > "'"$PATCHED"'/$(basename "$f")"; done' _ {} +
      SOURCES="$(find "$PATCHED" -name '*.swift')"
    fi
    (cd "$WORK/$m" && swiftc -swift-version 6 -enable-library-evolution -package-name omsyntax -module-name "Compiler$m" "${ALIAS[@]}" \
      -I "$WORK" -Xcc -fmodule-map-file="$SYNTAX_SRC/_SwiftSyntaxCShims/include/module.modulemap" \
      $SOURCES \
      -emit-module -emit-module-path "$WORK/Compiler$m.swiftmodule" -c)
  done
  mkdir -p "$PLUGIN_DIR"
  mv "$WORK"/* "$PLUGIN_DIR/" 2>/dev/null || cp -R "$WORK"/. "$PLUGIN_DIR/"
  touch "$BUILD_STAMP"
fi
OUT="$PLUGIN_DIR"

echo "== plugin"
TMPDIR="$(mktemp -d)"
cd "$TMPDIR"
swiftc -emit-library -o "$PLUGIN_DIR/libSwiftUIMacros.dylib" -module-name SwiftUIMacros \
  -I "$OUT" \
  -module-alias SwiftSyntax=CompilerSwiftSyntax -module-alias SwiftDiagnostics=CompilerSwiftDiagnostics \
  -module-alias SwiftParser=CompilerSwiftParser -module-alias SwiftParserDiagnostics=CompilerSwiftParserDiagnostics \
  -module-alias SwiftBasicFormat=CompilerSwiftBasicFormat -module-alias SwiftSyntaxBuilder=CompilerSwiftSyntaxBuilder \
  -module-alias SwiftSyntaxMacros=CompilerSwiftSyntaxMacros -module-alias SwiftOperators=CompilerSwiftOperators \
  -module-alias SwiftSyntaxMacroExpansion=CompilerSwiftSyntaxMacroExpansion \
  -module-alias SwiftIfConfig=CompilerSwiftIfConfig \
  -module-alias SwiftCompilerPluginMessageHandling=CompilerSwiftCompilerPluginMessageHandling \
  -module-alias SwiftIDEUtils=CompilerSwiftIDEUtils \
  -module-alias SwiftSyntax509=CompilerSwiftSyntax509 \
  -module-alias SwiftSyntax510=CompilerSwiftSyntax510 \
  -module-alias SwiftSyntax600=CompilerSwiftSyntax600 \
  -Xcc -fmodule-map-file="$SYNTAX_SRC/_SwiftSyntaxCShims/include/module.modulemap" \
  "$REPO/Tools/macros-plugin/Sources/SwiftUIMacros/"*.swift \
  -L"$HOST" -lSwiftSyntax -lSwiftDiagnostics -lSwiftParser -lSwiftParserDiagnostics \
  -lSwiftBasicFormat -lSwiftSyntaxBuilder -lSwiftSyntaxMacros -lSwiftOperators \
  -lSwiftSyntaxMacroExpansion -lSwiftCompilerPluginMessageHandling -lSwiftIDEUtils \
  -Xlinker -rpath -Xlinker "$HOST"
ls -la "$PLUGIN_DIR/libSwiftUIMacros.dylib"
