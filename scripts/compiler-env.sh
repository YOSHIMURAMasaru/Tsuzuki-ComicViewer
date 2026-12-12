# Sourced from scripts after changing to the repository root.
mkdir -p .build/manual .build/ModuleCache
export CLANG_MODULE_CACHE_PATH="$PWD/.build/ModuleCache"

TSUZUKI_SWIFT_FLAGS=(-swift-version 6 -target "$(uname -m)-apple-macosx13.0")
