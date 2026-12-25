#!/usr/bin/env bash
# Trimmed whisper.xcframework build for Ferry (iOS arm64 + iOS Simulator arm64 + macOS arm64):
# - Embeds only Whisper-used Metal kernels with deduplicated shared headers (GGML_METAL_WHISPER_ONLY=ON)
# - Omits unused Parakeet and CoreML targets
# - Links with -dead_strip + exported whisper_* API list and strips local symbols (keeping dSYMs)
set -euo pipefail

IOS_MIN_OS_VERSION=16.4
MACOS_MIN_OS_VERSION=14.0

OUT_DIR="${1:-build-apple}"
BASE_DIR="$(pwd)"

COMMON_C_FLAGS="-Wno-macro-redefined -Wno-shorten-64-to-32 -Wno-unused-command-line-argument -g"
COMMON_CXX_FLAGS="-Wno-macro-redefined -Wno-shorten-64-to-32 -Wno-unused-command-line-argument -g"

COMMON_CMAKE_ARGS=(
    -DCMAKE_XCODE_ATTRIBUTE_CODE_SIGNING_REQUIRED=NO
    -DCMAKE_XCODE_ATTRIBUTE_CODE_SIGNING_IDENTITY=""
    -DCMAKE_XCODE_ATTRIBUTE_CODE_SIGNING_ALLOWED=NO
    -DCMAKE_XCODE_ATTRIBUTE_DEBUG_INFORMATION_FORMAT="dwarf-with-dsym"
    -DCMAKE_XCODE_ATTRIBUTE_GCC_GENERATE_DEBUGGING_SYMBOLS=YES
    -DCMAKE_XCODE_ATTRIBUTE_COPY_PHASE_STRIP=NO
    -DCMAKE_XCODE_ATTRIBUTE_STRIP_INSTALLED_PRODUCT=NO
    -DCMAKE_XCODE_ATTRIBUTE_DEVELOPMENT_TEAM=ggml
    -DBUILD_SHARED_LIBS=OFF
    -DWHISPER_BUILD_EXAMPLES=OFF
    -DWHISPER_BUILD_TESTS=OFF
    -DWHISPER_BUILD_SERVER=OFF
    -DWHISPER_COREML=OFF
    -DGGML_METAL=ON
    -DGGML_METAL_EMBED_LIBRARY=ON
    -DGGML_METAL_WHISPER_ONLY=ON
    -DGGML_METAL_NDEBUG=ON
    -DGGML_METAL_USE_BF16=ON
    -DGGML_BLAS_DEFAULT=ON
    -DGGML_NATIVE=OFF
    -DGGML_OPENMP=OFF
)

rm -rf "$OUT_DIR" build-ios-sim build-ios-device build-macos

setup_framework_structure() {
    local build_dir="$1"
    local min_os_version="$2"
    local platform="$3"
    local framework_name="whisper"
    local header_path module_path plist_path platform_name sdk_name supported_platform device_family=""

    if [[ "$platform" == "macos" ]]; then
        mkdir -p "${build_dir}/framework/${framework_name}.framework/Versions/A/Headers"
        mkdir -p "${build_dir}/framework/${framework_name}.framework/Versions/A/Modules"
        mkdir -p "${build_dir}/framework/${framework_name}.framework/Versions/A/Resources"
        ln -sf A "${build_dir}/framework/${framework_name}.framework/Versions/Current"
        ln -sf Versions/Current/Headers "${build_dir}/framework/${framework_name}.framework/Headers"
        ln -sf Versions/Current/Modules "${build_dir}/framework/${framework_name}.framework/Modules"
        ln -sf Versions/Current/Resources "${build_dir}/framework/${framework_name}.framework/Resources"
        ln -sf Versions/Current/${framework_name} "${build_dir}/framework/${framework_name}.framework/${framework_name}"
        header_path="${build_dir}/framework/${framework_name}.framework/Versions/A/Headers/"
        module_path="${build_dir}/framework/${framework_name}.framework/Versions/A/Modules/"
        platform_name="macosx"
        sdk_name="macosx${min_os_version}"
        supported_platform="MacOSX"
        plist_path="${build_dir}/framework/${framework_name}.framework/Versions/A/Resources/Info.plist"
    else
        mkdir -p "${build_dir}/framework/${framework_name}.framework/Headers"
        mkdir -p "${build_dir}/framework/${framework_name}.framework/Modules"
        header_path="${build_dir}/framework/${framework_name}.framework/Headers/"
        module_path="${build_dir}/framework/${framework_name}.framework/Modules/"
        platform_name="iphoneos"
        sdk_name="iphoneos${min_os_version}"
        supported_platform="iPhoneOS"
        plist_path="${build_dir}/framework/${framework_name}.framework/Info.plist"
        device_family=$'    <key>UIDeviceFamily</key>\n    <array>\n        <integer>1</integer>\n        <integer>2</integer>\n    </array>'
    fi

    cp include/whisper.h           "${header_path}"
    cp ggml/include/ggml.h         "${header_path}"
    cp ggml/include/ggml-alloc.h   "${header_path}"
    cp ggml/include/ggml-backend.h "${header_path}"
    cp ggml/include/ggml-metal.h   "${header_path}"
    cp ggml/include/ggml-cpu.h     "${header_path}"
    cp ggml/include/ggml-blas.h    "${header_path}"

    cat > "${module_path}module.modulemap" << 'EOF'
framework module whisper {
    header "whisper.h"
    header "ggml.h"
    header "ggml-alloc.h"
    header "ggml-backend.h"
    header "ggml-metal.h"
    header "ggml-cpu.h"
    header "ggml-blas.h"

    link "c++"
    link framework "Accelerate"
    link framework "Metal"
    link framework "Foundation"

    export *
}
EOF

    cat > "${plist_path}" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>whisper</string>
    <key>CFBundleIdentifier</key>
    <string>org.ggml.whisper</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>whisper</string>
    <key>CFBundlePackageType</key>
    <string>FMWK</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>MinimumOSVersion</key>
    <string>${min_os_version}</string>
    <key>CFBundleSupportedPlatforms</key>
    <array>
        <string>${supported_platform}</string>
    </array>
${device_family}
    <key>DTPlatformName</key>
    <string>${platform_name}</string>
    <key>DTSDKName</key>
    <string>${sdk_name}</string>
</dict>
</plist>
EOF
}

link_framework() {
    local build_dir="$1"
    local release_dir="$2"
    local platform="$3"
    local is_simulator="$4"
    local output_lib sdk min_version_flag install_name

    if [[ "$platform" == "macos" ]]; then
        output_lib="${BASE_DIR}/${build_dir}/framework/whisper.framework/Versions/A/whisper"
        sdk="macosx"
        min_version_flag="-mmacosx-version-min=${MACOS_MIN_OS_VERSION}"
        install_name="@rpath/whisper.framework/Versions/Current/whisper"
    else
        output_lib="${BASE_DIR}/${build_dir}/framework/whisper.framework/whisper"
        if [[ "$is_simulator" == "true" ]]; then
            sdk="iphonesimulator"
            min_version_flag="-mios-simulator-version-min=${IOS_MIN_OS_VERSION}"
        else
            sdk="iphoneos"
            min_version_flag="-mios-version-min=${IOS_MIN_OS_VERSION}"
        fi
        install_name="@rpath/whisper.framework/whisper"
    fi

    local temp_dir="${BASE_DIR}/${build_dir}/temp"
    mkdir -p "${temp_dir}"

    local whisper_lib="${BASE_DIR}/${build_dir}/src/${release_dir}/libwhisper.a"
    local libs=(
        "${whisper_lib}"
        "${BASE_DIR}/${build_dir}/ggml/src/${release_dir}/libggml.a"
        "${BASE_DIR}/${build_dir}/ggml/src/${release_dir}/libggml-base.a"
        "${BASE_DIR}/${build_dir}/ggml/src/${release_dir}/libggml-cpu.a"
        "${BASE_DIR}/${build_dir}/ggml/src/ggml-metal/${release_dir}/libggml-metal.a"
        "${BASE_DIR}/${build_dir}/ggml/src/ggml-blas/${release_dir}/libggml-blas.a"
    )

    # Export only public whisper_* C API symbols so -dead_strip can remove unused
    # internal ggml/gguf/aneforge code and shrink __LINKEDIT dramatically.
    nm -gU "${whisper_lib}" 2>/dev/null \
        | awk '$2 == "T" && $3 ~ /^_whisper_/ { print $3 }' \
        | sort -u > "${temp_dir}/exports.txt"
    echo "Exporting $(wc -l < "${temp_dir}/exports.txt" | tr -d ' ') public whisper_* symbols for ${build_dir}"

    xcrun -sdk "${sdk}" clang++ -dynamiclib \
        -isysroot "$(xcrun --sdk "${sdk}" --show-sdk-path)" \
        -arch arm64 \
        ${min_version_flag} \
        -Wl,-dead_strip \
        -Wl,-exported_symbols_list,"${temp_dir}/exports.txt" \
        "${libs[@]}" \
        -framework Foundation -framework Metal -framework Accelerate \
        -install_name "${install_name}" \
        -o "${output_lib}"

    if [[ "$is_simulator" == "false" && "$platform" == "ios" ]]; then
        xcrun vtool -set-build-version ios "${IOS_MIN_OS_VERSION}" "${IOS_MIN_OS_VERSION}" -replace \
            -output "${output_lib}" "${output_lib}"
    fi

    mkdir -p "${BASE_DIR}/${build_dir}/dSYMs"
    xcrun dsymutil "${output_lib}" -o "${BASE_DIR}/${build_dir}/dSYMs/whisper.dSYM"
    xcrun strip -x "${output_lib}" -o "${temp_dir}/stripped_lib"
    mv "${temp_dir}/stripped_lib" "${output_lib}"
    rm -rf "${output_lib}.dSYM" "${temp_dir}"
}

echo "Building whisper for iOS simulator (arm64)..."
cmake -B build-ios-sim -G Xcode \
    "${COMMON_CMAKE_ARGS[@]}" \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=${IOS_MIN_OS_VERSION} \
    -DIOS=ON \
    -DCMAKE_SYSTEM_NAME=iOS \
    -DCMAKE_OSX_SYSROOT=iphonesimulator \
    -DCMAKE_OSX_ARCHITECTURES="arm64" \
    -DCMAKE_XCODE_ATTRIBUTE_SUPPORTED_PLATFORMS=iphonesimulator \
    -DCMAKE_C_FLAGS="${COMMON_C_FLAGS}" \
    -DCMAKE_CXX_FLAGS="${COMMON_CXX_FLAGS}" \
    -S .
cmake --build build-ios-sim --config Release --target whisper ggml ggml-base ggml-cpu ggml-metal ggml-blas -- -quiet

echo "Building whisper for iOS device (arm64)..."
cmake -B build-ios-device -G Xcode \
    "${COMMON_CMAKE_ARGS[@]}" \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=${IOS_MIN_OS_VERSION} \
    -DCMAKE_OSX_SYSROOT=iphoneos \
    -DCMAKE_OSX_ARCHITECTURES="arm64" \
    -DCMAKE_XCODE_ATTRIBUTE_SUPPORTED_PLATFORMS=iphoneos \
    -DCMAKE_C_FLAGS="${COMMON_C_FLAGS}" \
    -DCMAKE_CXX_FLAGS="${COMMON_CXX_FLAGS}" \
    -S .
cmake --build build-ios-device --config Release --target whisper ggml ggml-base ggml-cpu ggml-metal ggml-blas -- -quiet

echo "Building whisper for macOS (arm64)..."
cmake -B build-macos -G Xcode \
    "${COMMON_CMAKE_ARGS[@]}" \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=${MACOS_MIN_OS_VERSION} \
    -DCMAKE_OSX_ARCHITECTURES="arm64" \
    -DCMAKE_C_FLAGS="${COMMON_C_FLAGS}" \
    -DCMAKE_CXX_FLAGS="${COMMON_CXX_FLAGS}" \
    -S .
cmake --build build-macos --config Release --target whisper ggml ggml-base ggml-cpu ggml-metal ggml-blas -- -quiet

setup_framework_structure "build-ios-sim" ${IOS_MIN_OS_VERSION} "ios"
setup_framework_structure "build-ios-device" ${IOS_MIN_OS_VERSION} "ios"
setup_framework_structure "build-macos" ${MACOS_MIN_OS_VERSION} "macos"

link_framework "build-ios-sim" "Release-iphonesimulator" "ios" "true"
link_framework "build-ios-device" "Release-iphoneos" "ios" "false"
link_framework "build-macos" "Release" "macos" "false"

mkdir -p "$OUT_DIR"
xcodebuild -create-xcframework \
    -framework "${BASE_DIR}/build-ios-sim/framework/whisper.framework" \
    -debug-symbols "${BASE_DIR}/build-ios-sim/dSYMs/whisper.dSYM" \
    -framework "${BASE_DIR}/build-ios-device/framework/whisper.framework" \
    -debug-symbols "${BASE_DIR}/build-ios-device/dSYMs/whisper.dSYM" \
    -framework "${BASE_DIR}/build-macos/framework/whisper.framework" \
    -debug-symbols "${BASE_DIR}/build-macos/dSYMs/whisper.dSYM" \
    -output "${OUT_DIR}/whisper.xcframework"

echo "Built trimmed xcframework at ${OUT_DIR}/whisper.xcframework"
ls -lh "${OUT_DIR}/whisper.xcframework/ios-arm64/whisper.framework/whisper"
size -m "${OUT_DIR}/whisper.xcframework/ios-arm64/whisper.framework/whisper" | head -35
