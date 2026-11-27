# SPDX-License-Identifier: MIT
include(ExternalProject)
set(MINE_XAR_SOURCE "${CMAKE_SOURCE_DIR}/.cache/sources/xar-5fa4675419cfec60ac19a9c7f7c2d0e7c831a497"
    CACHE PATH "Locked portable XAR source")
if(NOT EXISTS "${MINE_XAR_SOURCE}/xar/configure")
  message(FATAL_ERROR "Run python3 tools/fetch_sources.py xar first")
endif()
pkg_check_modules(MINE_XAR_DEPS REQUIRED IMPORTED_TARGET libxml-2.0>=2.13 libcrypto liblzma zlib libacl)
find_package(BZip2 REQUIRED)
find_program(MINE_GNU_MAKE NAMES gmake make REQUIRED)
set(MINE_XAR_BUILD "${CMAKE_BINARY_DIR}/host-xar")
ExternalProject_Add(mine_xar_engine
  DOWNLOAD_COMMAND "" UPDATE_COMMAND "" PATCH_COMMAND ""
  SOURCE_DIR "${MINE_XAR_SOURCE}/xar" BINARY_DIR "${MINE_XAR_BUILD}"
  CONFIGURE_COMMAND "${CMAKE_COMMAND}" -E env "CC=${CMAKE_C_COMPILER}" "CFLAGS=-O2 -fPIC"
    <SOURCE_DIR>/configure --disable-shared --enable-static
  BUILD_COMMAND "${MINE_GNU_MAKE}" -j3 lib_static
  BUILD_BYPRODUCTS "${MINE_XAR_BUILD}/lib/libxar.a" INSTALL_COMMAND "")
add_dependencies(mine_core mine_xar_engine)
target_include_directories(mine_core PRIVATE "${MINE_XAR_BUILD}/include")
target_link_libraries(mine_core PRIVATE "${MINE_XAR_BUILD}/lib/libxar.a" PkgConfig::MINE_XAR_DEPS BZip2::BZip2)
target_link_options(mine PRIVATE "LINKER:--exclude-libs,libxar.a")
install(FILES third_party/licenses/xar.txt DESTINATION share/licenses/mine)
install(FILES third_party/licenses/libxml2.txt DESTINATION share/licenses/mine)
install(DIRECTORY "${MINE_XAR_SOURCE}/xar/lib/" DESTINATION share/mine/upstream/xar/lib
        FILES_MATCHING PATTERN "*.c" PATTERN "*.h")
