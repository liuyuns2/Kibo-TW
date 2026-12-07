# Cabbird's desktop launcher and support code, compiled with its original mapper.
enable_language(ASM_MASM)
set(KIBO_LAUNCHER_SOURCE_DIR "${CMAKE_CURRENT_SOURCE_DIR}/launcher")
set(CABBIRD_GENERATED_DIR "${CMAKE_CURRENT_BINARY_DIR}/generated/launcher")
set(CABBIRD_VERSION_STRING "${KIBO_VERSION_STRING}")
file(MAKE_DIRECTORY "${CABBIRD_GENERATED_DIR}/cabbird/sdk")
configure_file("${KIBO_LAUNCHER_SOURCE_DIR}/cmake/version.h.in"
    "${CABBIRD_GENERATED_DIR}/cabbird/sdk/configured_version.h" @ONLY)

include("${CMAKE_CURRENT_SOURCE_DIR}/cmake/EmbedBytes.cmake")
set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS
    "${KIBO_LAUNCHER_SOURCE_DIR}/locales/host/en-US.json")
file(READ "${KIBO_LAUNCHER_SOURCE_DIR}/locales/host/en-US.json" launcher_catalog)
kibo_string_literals(CABBIRD_HOST_EN_US_CATALOG_LITERALS "${launcher_catalog}")
configure_file("${KIBO_LAUNCHER_SOURCE_DIR}/cmake/i18n_embedded_catalog.hpp.in"
    "${CABBIRD_GENERATED_DIR}/cabbird/i18n_embedded_catalog.hpp" @ONLY)

file(TO_CMAKE_PATH "${CMAKE_CURRENT_SOURCE_DIR}/assets/kibo-logo.png" CABBIRD_LAUNCHER_LOGO_PATH)
file(TO_CMAKE_PATH "${KIBO_LAUNCHER_SOURCE_DIR}/apps/launcher/KiboLauncher.ico" CABBIRD_LAUNCHER_ICON_PATH)
configure_file("${KIBO_LAUNCHER_SOURCE_DIR}/apps/launcher/KiboLauncher.rc.in"
    "${CABBIRD_GENERATED_DIR}/KiboLauncher.rc" @ONLY)
include("${KIBO_LAUNCHER_SOURCE_DIR}/cmake/CabbirdShaders.cmake")

FetchContent_Declare(miniz
    URL https://github.com/richgel999/miniz/releases/download/3.0.2/miniz-3.0.2.zip
    URL_HASH SHA256=ada38db0b703a56d3dd6d57bf84a9c5d664921d870d8fea4db153979fb5332c5
    DOWNLOAD_EXTRACT_TIMESTAMP TRUE)
FetchContent_MakeAvailable(miniz)
add_library(kibo_launcher_miniz STATIC "${miniz_SOURCE_DIR}/miniz.c")
target_include_directories(kibo_launcher_miniz PUBLIC "${miniz_SOURCE_DIR}")

add_executable(kibo_launcher WIN32
    "${KIBO_LAUNCHER_SOURCE_DIR}/apps/launcher/main.cpp"
    "${KIBO_LAUNCHER_SOURCE_DIR}/apps/launcher/KiboLauncher.manifest"
    "${CABBIRD_GENERATED_DIR}/KiboLauncher.rc"
    ${CABBIRD_GLASS_SHADER_HEADERS}
    "${KIBO_LAUNCHER_SOURCE_DIR}/src/launcher/manual_map.cpp"
    "${KIBO_LAUNCHER_SOURCE_DIR}/src/launcher/manual_map_remote.asm"
    "${KIBO_LAUNCHER_SOURCE_DIR}/src/launcher/configuration.cpp"
    "${KIBO_LAUNCHER_SOURCE_DIR}/src/launcher/release_update.cpp"
    "${KIBO_LAUNCHER_SOURCE_DIR}/src/render/dx11/liquid_glass.cpp"
    "${KIBO_LAUNCHER_SOURCE_DIR}/src/ui/cabbird_ui_theme.cpp"
    "${KIBO_LAUNCHER_SOURCE_DIR}/src/ui/platform_ui_layout.cpp"
    "${KIBO_LAUNCHER_SOURCE_DIR}/src/ui/ui_resource_decoder.cpp"
    "${KIBO_LAUNCHER_SOURCE_DIR}/src/ui/platform_notice.cpp"
    "${KIBO_LAUNCHER_SOURCE_DIR}/src/i18n/i18n.cpp"
    "${KIBO_LAUNCHER_SOURCE_DIR}/src/platform/windows/config.cpp"
    "${KIBO_LAUNCHER_SOURCE_DIR}/src/repository/runtime_launch.cpp"
    "${KIBO_LAUNCHER_SOURCE_DIR}/src/repository/artifact_crypto.cpp"
    "${KIBO_LAUNCHER_SOURCE_DIR}/src/repository/safe_zip.cpp"
    "${KIBO_LAUNCHER_SOURCE_DIR}/src/services/reliable_storage.cpp"
    "${KIBO_LAUNCHER_SOURCE_DIR}/src/plugin/semver.cpp"
    "${KIBO_LAUNCHER_SOURCE_DIR}/src/plugin/plugin_package.cpp"
    "${CMAKE_CURRENT_SOURCE_DIR}/src/settings.cpp"
    "${CMAKE_CURRENT_SOURCE_DIR}/src/telemetry.cpp")
set_target_properties(kibo_launcher PROPERTIES OUTPUT_NAME KiboLauncher)
target_include_directories(kibo_launcher PRIVATE
    "${CABBIRD_GENERATED_DIR}" "${KIBO_LAUNCHER_SOURCE_DIR}/include" "${CMAKE_CURRENT_SOURCE_DIR}/include")
target_compile_definitions(kibo_launcher PRIVATE UNICODE _UNICODE WIN32_LEAN_AND_MEAN
    NOMINMAX _CRT_SECURE_NO_WARNINGS CABBIRD_USE_CONFIGURED_VERSION KIBO_VERSION_STRING="${KIBO_VERSION_STRING}")
target_compile_options(kibo_launcher PRIVATE $<$<COMPILE_LANGUAGE:CXX>:/W3;/EHsc;/utf-8>)
target_link_options(kibo_launcher PRIVATE /MANIFESTUAC:NO "/PDBALTPATH:$<TARGET_PDB_FILE_NAME:kibo_launcher>")
target_link_libraries(kibo_launcher PRIVATE kibo_imgui kibo_launcher_miniz nlohmann_json::nlohmann_json
    d3d11 dxgi dxguid dwmapi dcomp d3dcompiler shell32 ole32 comdlg32 windowscodecs
    bcrypt winhttp psapi pathcch shlwapi dbghelp advapi32)

install(TARGETS kibo_launcher RUNTIME DESTINATION . COMPONENT GameRuntime)
install(FILES "${KIBO_LAUNCHER_SOURCE_DIR}/KiboLauncher.json" DESTINATION . COMPONENT GameRuntime)
install(DIRECTORY "${KIBO_LAUNCHER_SOURCE_DIR}/locales/host"
    DESTINATION Kibo/locales COMPONENT GameRuntime)
install(FILES "${KIBO_LAUNCHER_SOURCE_DIR}/assets/fonts/NotoSansCJKsc-Regular.ttf"
    DESTINATION Kibo/assets/fonts COMPONENT GameRuntime)
install(FILES "${KIBO_LAUNCHER_SOURCE_DIR}/third_party/licenses/noto-sans-cjk-LICENSE.txt"
    DESTINATION Kibo/third_party/licenses COMPONENT GameRuntime)
install(FILES "${miniz_SOURCE_DIR}/LICENSE" DESTINATION Kibo/third_party/licenses
    RENAME miniz-LICENSE.txt COMPONENT GameRuntime)
install(FILES "$<TARGET_PDB_FILE:kibo_launcher>" DESTINATION symbols COMPONENT Symbols)
