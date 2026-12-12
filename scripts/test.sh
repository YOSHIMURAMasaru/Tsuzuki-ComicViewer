#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/compiler-env.sh
swiftc "${TSUZUKI_SWIFT_FLAGS[@]}" -parse-as-library -whole-module-optimization -emit-module -emit-object -module-name ReaderCore -I Sources/ArchiveBridge/include Sources/ReaderCore/*.swift -emit-module-path .build/manual/ReaderCore.swiftmodule -o .build/manual/ReaderCore.o
swiftc "${TSUZUKI_SWIFT_FLAGS[@]}" -parse-as-library -I Sources/ArchiveBridge/include -I .build/manual Tests/ReaderCoreTests/ReaderCoreTests.swift .build/manual/ReaderCore.o -larchive -o .build/manual/ReaderCoreChecks
.build/manual/ReaderCoreChecks
