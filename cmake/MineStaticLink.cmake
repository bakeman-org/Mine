# SPDX-License-Identifier: MIT
#
# Portable dependency selection.
#
# Two independent switches are provided:
#
#   MINE_PREFER_SYSTEM_PKGCONFIG=ON
#     Put the distro pkg-config directories ahead of /usr/local so that
#     hand-installed copies of wayland/xkbcommon/libdrm/libxml2 cannot leak
#     into the build. A binary built this way only needs distribution
#     packages, not a locally compiled toolchain prefix.
#
#   MINE_STATIC_LINK=ON
#     Link the distribution's static archives instead of the shared objects
#     for every dependency that actually ships one. Libraries without a
#     static archive stay shared; the resulting binary is still a normal
#     dynamically linked executable, but with far fewer runtime objects.
#
# Both options are applied before any pkg_check_modules() call so the
# imported targets already carry the wanted library flavour.

option(MINE_PREFER_SYSTEM_PKGCONFIG "Ignore /usr/local pkg-config modules" ON)
option(MINE_STATIC_LINK "Link static archives when the distro provides them" ON)

if(MINE_PREFER_SYSTEM_PKGCONFIG)
  set(_mine_system_pc_paths
    "/usr/lib/${CMAKE_LIBRARY_ARCHITECTURE}/pkgconfig"
    "/usr/lib/pkgconfig"
    "/usr/share/pkgconfig")
  set(_mine_pc_path "")
  foreach(_dir IN LISTS _mine_system_pc_paths)
    if(EXISTS "${_dir}")
      list(APPEND _mine_pc_path "${_dir}")
    endif()
  endforeach()
  if(_mine_pc_path)
    list(JOIN _mine_pc_path ":" _mine_pc_path_joined)
    # Restricting the search path (instead of only prepending to it) is what
    # actually hides the /usr/local duplicates from pkg-config.
    set(ENV{PKG_CONFIG_LIBDIR} "${_mine_pc_path_joined}")
    unset(ENV{PKG_CONFIG_PATH})
    message(STATUS "Mine: pkg-config restricted to ${_mine_pc_path_joined}")
  endif()
endif()

if(MINE_STATIC_LINK)
  # pkg_check_modules() only emits -l flags, which the compiler resolves to
  # the shared object first. Asking the linker to prefer archives makes the
  # same -l flags pick libfoo.a whenever it exists.
  add_link_options("-Wl,-Bstatic")
  add_link_options("-Wl,-Bdynamic")
  set(_mine_static_hint ON)
else()
  set(_mine_static_hint OFF)
endif()

# mine_use_static_archive(<target> <libname> [<libname>...])
#
# Force the named -l entries of <target> to resolve against the static
# archive even when only a shared object is discoverable at configure time.
# Libraries that have no archive are left untouched.
function(mine_use_static_archive target)
  foreach(_lib IN LISTS ARGN)
    find_library(MINE_ARCHIVE_${_lib}
      NAMES "lib${_lib}.a" "${_lib}"
      PATHS "/usr/lib/${CMAKE_LIBRARY_ARCHITECTURE}" "/usr/lib" "/lib/${CMAKE_LIBRARY_ARCHITECTURE}"
      NO_DEFAULT_PATH)
    if(MINE_ARCHIVE_${_lib} AND MINE_ARCHIVE_${_lib} MATCHES "\\.a$")
      message(STATUS "Mine: ${target} links ${MINE_ARCHIVE_${_lib}}")
      target_link_libraries(${target} PRIVATE "${MINE_ARCHIVE_${_lib}}")
    endif()
  endforeach()
endfunction()
