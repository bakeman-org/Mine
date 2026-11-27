# SPDX-License-Identifier: MIT
# The APFS reader is a separate host process, invoked by the guest hdiutil.
pkg_check_modules(MINE_FUSE3 REQUIRED IMPORTED_TARGET fuse3)
file(GLOB apfs_driver_sources CONFIGURE_DEPENDS "${MINE_APFS_SOURCE}/ApfsLib/*.cpp" "${MINE_APFS_SOURCE}/Crypto/*.cpp")
# Match the upstream apfs target. Its standalone Windows VDI experiment is excluded.
list(REMOVE_ITEM apfs_driver_sources "${MINE_APFS_SOURCE}/ApfsLib/DeviceVDI.cpp")
file(GLOB apfs_lzfse_sources CONFIGURE_DEPENDS "${MINE_LZFSE_SOURCE}/src/*.c")
list(REMOVE_ITEM apfs_lzfse_sources "${MINE_LZFSE_SOURCE}/src/lzfse_main.c")
add_executable(mine-apfs-fuse "${MINE_APFS_SOURCE}/apfsfuse/ApfsFuse.cpp" ${apfs_driver_sources} ${apfs_lzfse_sources})
set_source_files_properties("${MINE_APFS_SOURCE}/ApfsLib/PList.cpp" PROPERTIES COMPILE_OPTIONS "-include;cstdint")
target_compile_definitions(mine-apfs-fuse PRIVATE _FILE_OFFSET_BITS=64 _DARWIN_USE_64_BIT_INODE)
target_include_directories(mine-apfs-fuse PRIVATE "${MINE_APFS_SOURCE}" "${MINE_LZFSE_SOURCE}/src")
target_link_libraries(mine-apfs-fuse PRIVATE PkgConfig::MINE_FUSE3 z bz2)
set_target_properties(mine-apfs-fuse PROPERTIES CXX_STANDARD 11 OUTPUT_NAME apfs-fuse
  RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/runtime/usr/libexec/mine")
add_dependencies(mine mine-apfs-fuse)
install(TARGETS mine-apfs-fuse RUNTIME DESTINATION ${CMAKE_INSTALL_LIBDIR}/mine/runtime/usr/libexec/mine)
install(FILES third_party/licenses/apfs-fuse.txt DESTINATION share/licenses/mine)
install(FILES third_party/recipes/apfs-fuse.json cmake/ApfsImageDriver.cmake DESTINATION share/mine/upstream/apfs-fuse)
install(DIRECTORY "${MINE_APFS_SOURCE}/ApfsLib" "${MINE_APFS_SOURCE}/Crypto" "${MINE_APFS_SOURCE}/apfsfuse" DESTINATION share/mine/upstream/apfs-fuse)
install(FILES "${MINE_APFS_SOURCE}/CMakeLists.txt" "${MINE_APFS_SOURCE}/LICENSE" DESTINATION share/mine/upstream/apfs-fuse)
install(DIRECTORY "${MINE_LZFSE_SOURCE}/src/" DESTINATION share/mine/upstream/apfs-fuse/3rdparty/lzfse/src)
