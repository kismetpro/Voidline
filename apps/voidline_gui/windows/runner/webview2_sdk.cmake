# Headers and static loader only. The installed Evergreen runtime is discovered
# at runtime; this build never downloads or installs a browser runtime.
set(VOIDLINE_WEBVIEW2_VERSION "1.0.4443.33")
# NuGet's PackageHash (SHA-512), decoded from base64 to hexadecimal for CMake.
set(VOIDLINE_WEBVIEW2_SHA512 "88d0ce91b8921cd79f29564649972cea032ec8220077cef84cbfce223910574061e345590ded3c78117f0cd0350c05a7be742aa55c876e3d8b19d3f834aa7039")
set(VOIDLINE_WEBVIEW2_PACKAGE "${CMAKE_BINARY_DIR}/webview2-${VOIDLINE_WEBVIEW2_VERSION}.nupkg")
set(VOIDLINE_WEBVIEW2_ROOT "${CMAKE_BINARY_DIR}/webview2-${VOIDLINE_WEBVIEW2_VERSION}")
if(DEFINED ENV{VOIDLINE_WEBVIEW2_NUPKG})
  set(VOIDLINE_WEBVIEW2_PACKAGE "$ENV{VOIDLINE_WEBVIEW2_NUPKG}")
endif()
if(NOT EXISTS "${VOIDLINE_WEBVIEW2_PACKAGE}")
  file(DOWNLOAD
    "https://api.nuget.org/v3-flatcontainer/microsoft.web.webview2/${VOIDLINE_WEBVIEW2_VERSION}/microsoft.web.webview2.${VOIDLINE_WEBVIEW2_VERSION}.nupkg"
    "${VOIDLINE_WEBVIEW2_PACKAGE}"
    EXPECTED_HASH "SHA512=${VOIDLINE_WEBVIEW2_SHA512}"
    TLS_VERIFY ON TIMEOUT 120 STATUS VOIDLINE_WEBVIEW2_DOWNLOAD)
  list(GET VOIDLINE_WEBVIEW2_DOWNLOAD 0 VOIDLINE_WEBVIEW2_STATUS)
  if(NOT VOIDLINE_WEBVIEW2_STATUS EQUAL 0)
    message(FATAL_ERROR "The pinned WebView2 SDK could not be fetched.")
  endif()
endif()
file(SHA512 "${VOIDLINE_WEBVIEW2_PACKAGE}" VOIDLINE_WEBVIEW2_ACTUAL_SHA512)
if(NOT VOIDLINE_WEBVIEW2_ACTUAL_SHA512 STREQUAL VOIDLINE_WEBVIEW2_SHA512)
  message(FATAL_ERROR "WebView2 SDK package digest mismatch.")
endif()
# Re-extract verified bytes, so a stale cache cannot substitute a header/loader.
file(MAKE_DIRECTORY "${VOIDLINE_WEBVIEW2_ROOT}")
execute_process(COMMAND "${CMAKE_COMMAND}" -E tar xf "${VOIDLINE_WEBVIEW2_PACKAGE}"
  WORKING_DIRECTORY "${VOIDLINE_WEBVIEW2_ROOT}" RESULT_VARIABLE VOIDLINE_WEBVIEW2_EXTRACT)
if(NOT VOIDLINE_WEBVIEW2_EXTRACT EQUAL 0)
  message(FATAL_ERROR "The pinned WebView2 SDK could not be extracted.")
endif()
if(FLUTTER_TARGET_PLATFORM STREQUAL "windows-arm64")
  set(VOIDLINE_WEBVIEW2_ARCH "arm64")
elseif(FLUTTER_TARGET_PLATFORM STREQUAL "windows-x64")
  set(VOIDLINE_WEBVIEW2_ARCH "x64")
else()
  message(FATAL_ERROR "Unsupported WebView2 target architecture.")
endif()
if(NOT EXISTS "${VOIDLINE_WEBVIEW2_ROOT}/build/native/include/WebView2.h" OR
   NOT EXISTS "${VOIDLINE_WEBVIEW2_ROOT}/build/native/${VOIDLINE_WEBVIEW2_ARCH}/WebView2LoaderStatic.lib")
  message(FATAL_ERROR "The pinned WebView2 SDK lacks native files for ${VOIDLINE_WEBVIEW2_ARCH}.")
endif()
target_include_directories(${BINARY_NAME} SYSTEM PRIVATE "${VOIDLINE_WEBVIEW2_ROOT}/build/native/include")
target_link_libraries(${BINARY_NAME} PRIVATE
  "${VOIDLINE_WEBVIEW2_ROOT}/build/native/${VOIDLINE_WEBVIEW2_ARCH}/WebView2LoaderStatic.lib"
  "bcrypt.lib" "version.lib")
