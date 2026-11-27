# SPDX-License-Identifier: MIT
set(MINE_FFMPEG_VIDEO_SOURCE "${CMAKE_SOURCE_DIR}/.cache/sources/FFmpeg-n8.0.1"
  CACHE PATH "Locked LGPL FFmpeg H.264 hardware encoding/decoding and sound-file sources")
if(NOT EXISTS "${MINE_FFMPEG_VIDEO_SOURCE}/configure")
  message(FATAL_ERROR "Prepare the locked video decoder with python3 tools/fetch_sources.py ffmpeg-video")
endif()
set(MINE_NV_CODEC_HEADERS_SOURCE "${CMAKE_SOURCE_DIR}/.cache/sources/nv-codec-headers-n12.1.14.0"
  CACHE PATH "Locked MIT FFmpeg NVIDIA codec API headers")
if(NOT EXISTS "${MINE_NV_CODEC_HEADERS_SOURCE}/include/ffnvcodec/nvEncodeAPI.h")
  message(FATAL_ERROR "Prepare hardware codec sources with python3 tools/fetch_sources.py ffmpeg-video")
endif()
file(GLOB MINE_NV_CODEC_HEADER_INPUTS CONFIGURE_DEPENDS "${MINE_NV_CODEC_HEADERS_SOURCE}/include/ffnvcodec/*.h")
find_package(Python3 3.12 REQUIRED COMPONENTS Interpreter)
pkg_check_modules(MINE_VIDEO_VAAPI REQUIRED IMPORTED_TARGET libva)
set(MINE_VIDEO_PREFIX "${CMAKE_BINARY_DIR}/host-video")
file(MAKE_DIRECTORY "${MINE_VIDEO_PREFIX}/include")
set(MINE_VIDEO_HEADERS "${CMAKE_SOURCE_DIR}/experimental/metal/vendor")
file(GLOB MINE_VIDEO_HEADER_INPUTS CONFIGURE_DEPENDS
  "${MINE_VIDEO_HEADERS}/vulkan/*.h" "${MINE_VIDEO_HEADERS}/vk_video/*.h")
add_custom_command(OUTPUT "${MINE_VIDEO_PREFIX}/build-record.json"
  "${MINE_VIDEO_PREFIX}/lib/libavcodec.so.62" "${MINE_VIDEO_PREFIX}/lib/libavutil.so.60"
  "${MINE_VIDEO_PREFIX}/lib/libavformat.so.62" "${MINE_VIDEO_PREFIX}/lib/libswresample.so.6"
  "${MINE_VIDEO_PREFIX}/lib/libswscale.so.9"
  COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_host_video.py"
    --source "${MINE_FFMPEG_VIDEO_SOURCE}" --nv-codec-headers "${MINE_NV_CODEC_HEADERS_SOURCE}"
    --prefix "${MINE_VIDEO_PREFIX}" --jobs 4
  DEPENDS tools/build_host_video.py third_party/recipes/ffmpeg-video.json
    third_party/patches/ffmpeg-video-vulkan.patch ${MINE_VIDEO_HEADER_INPUTS}
    third_party/sources.lock.json third_party/recipes/nv-codec-headers.json
    ${MINE_NV_CODEC_HEADER_INPUTS} "${MINE_NV_CODEC_HEADERS_SOURCE}/ffnvcodec.pc.in"
    "${MINE_FFMPEG_VIDEO_SOURCE}/configure"
  VERBATIM)
add_custom_target(mine_video_codec DEPENDS "${MINE_VIDEO_PREFIX}/build-record.json")
foreach(name IN ITEMS avcodec avutil avformat swresample swscale)
  if(name STREQUAL "avcodec")
    set(major 62)
  elseif(name STREQUAL "avformat")
    set(major 62)
  elseif(name STREQUAL "swresample")
    set(major 6)
  elseif(name STREQUAL "swscale")
    set(major 9)
  else()
    set(major 60)
  endif()
  add_library(mine_video_${name} SHARED IMPORTED GLOBAL)
  set_target_properties(mine_video_${name} PROPERTIES
    IMPORTED_LOCATION "${MINE_VIDEO_PREFIX}/lib/lib${name}.so.${major}")
endforeach()
add_dependencies(mine_core mine_video_codec)
target_sources(mine_core PRIVATE src/platform/decode.cpp src/platform/encode.cpp src/platform/sound_file.cpp)
pkg_check_modules(MINE_VIDEO_GBM QUIET IMPORTED_TARGET gbm)
if(MINE_VIDEO_GBM_FOUND)
  set_property(SOURCE src/platform/decode.cpp APPEND PROPERTY COMPILE_DEFINITIONS MINE_HAVE_VIDEO_GBM=1)
  target_link_libraries(mine_core PRIVATE PkgConfig::MINE_VIDEO_GBM)
endif()
target_include_directories(mine_core PRIVATE "${MINE_VIDEO_PREFIX}/include" "${MINE_VIDEO_HEADERS}")
target_link_libraries(mine_core PRIVATE mine_video_avformat mine_video_swresample mine_video_swscale mine_video_avcodec mine_video_avutil PkgConfig::MINE_VIDEO_VAAPI)
set_property(TARGET mine APPEND PROPERTY BUILD_RPATH "${MINE_VIDEO_PREFIX}/lib")
set_property(TARGET mine APPEND PROPERTY INSTALL_RPATH "$ORIGIN/../lib/mine/video")
install(DIRECTORY "${MINE_VIDEO_PREFIX}/lib/" DESTINATION lib/mine/video
  FILES_MATCHING PATTERN "*.so*")
install(FILES third_party/licenses/FFmpeg-LGPL-2.1.txt DESTINATION share/licenses/mine)
install(FILES third_party/licenses/nv-codec-headers-MIT.txt DESTINATION share/licenses/mine)
install(FILES third_party/recipes/ffmpeg-video.json third_party/patches/ffmpeg-video-vulkan.patch
  tools/build_host_video.py "${MINE_VIDEO_PREFIX}/build-record.json"
  DESTINATION share/mine/upstream/ffmpeg-video)
install(DIRECTORY "${MINE_FFMPEG_VIDEO_SOURCE}/" DESTINATION share/mine/upstream/ffmpeg-video/source)
install(DIRECTORY "${MINE_VIDEO_HEADERS}/vulkan" "${MINE_VIDEO_HEADERS}/vk_video"
  DESTINATION share/mine/upstream/ffmpeg-video/headers FILES_MATCHING PATTERN "*.h")
install(FILES third_party/recipes/nv-codec-headers.json DESTINATION share/mine/upstream/nv-codec-headers)
install(DIRECTORY "${MINE_NV_CODEC_HEADERS_SOURCE}/" DESTINATION share/mine/upstream/nv-codec-headers/source)

install(FILES third_party/licenses/Vulkan-Headers-MIT.txt DESTINATION share/licenses/mine)
