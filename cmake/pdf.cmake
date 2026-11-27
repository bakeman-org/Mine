# SPDX-License-Identifier: MIT
include(ExternalProject)
set(MINE_POPPLER_SOURCE "${CMAKE_SOURCE_DIR}/.cache/sources/poppler-26.11.0" CACHE PATH "Locked Poppler source")
if(NOT EXISTS "${MINE_POPPLER_SOURCE}/cpp/poppler-page-renderer.cpp")
  message(FATAL_ERROR "Prepare the locked PDF renderer with python3 tools/fetch_sources.py graphics")
endif()
ExternalProject_Add(mine_pdf_engine
  SOURCE_DIR "${MINE_POPPLER_SOURCE}" BINARY_DIR "${CMAKE_BINARY_DIR}/host-poppler"
  DOWNLOAD_COMMAND "" UPDATE_COMMAND "" PATCH_COMMAND ""
  CMAKE_ARGS "-DCMAKE_PROJECT_TOP_LEVEL_INCLUDES=${CMAKE_SOURCE_DIR}/cmake/pdf-helper.cmake"
    "-DMINE_PDF_HELPER_SOURCE=${CMAKE_SOURCE_DIR}/src/platform/pdf/main.cpp"
    "-DMINE_PDF_OUTPUT_DIR=${CMAKE_BINARY_DIR}/bin" "-DCMAKE_CXX_COMPILER=${CMAKE_CXX_COMPILER}"
    "-DCMAKE_C_COMPILER=${CMAKE_C_COMPILER}" -DCMAKE_BUILD_TYPE=Release
    "-DCMAKE_CXX_FLAGS_RELEASE=-O1 -DNDEBUG" -DBUILD_SHARED_LIBS=OFF -DENABLE_CPP=ON
    -DENABLE_QT5=OFF -DENABLE_QT6=OFF -DENABLE_GLIB=OFF -DENABLE_UTILS=OFF
    -DBUILD_MANUAL_TESTS=OFF -DBUILD_CPP_TESTS=OFF -DENABLE_BOOST=OFF
    -DENABLE_LIBJPEG=OFF -DENABLE_LIBOPENJPEG=OFF -DENABLE_LIBTIFF=OFF -DENABLE_LCMS=OFF
    -DENABLE_NSS3=OFF -DENABLE_GPGME=OFF -DENABLE_LIBCURL=OFF -DENABLE_BROTLI=OFF
    -DENABLE_HARFBUZZ=OFF -DCMAKE_DISABLE_FIND_PACKAGE_Cairo=ON -DCMAKE_DISABLE_FIND_PACKAGE_PNG=ON
  BUILD_COMMAND "${CMAKE_COMMAND}" --build <BINARY_DIR> --target mine-pdf-render --parallel 3
  BUILD_ALWAYS TRUE BUILD_BYPRODUCTS "${CMAKE_BINARY_DIR}/bin/mine-pdf-render" INSTALL_COMMAND "")
install(PROGRAMS "${CMAKE_BINARY_DIR}/bin/mine-pdf-render" DESTINATION bin)
install(DIRECTORY "${MINE_POPPLER_SOURCE}/" DESTINATION share/mine/upstream/poppler)
install(DIRECTORY third_party/stb-image/ DESTINATION share/mine/upstream/stb-image)
install(FILES third_party/licenses/Poppler-COPYING third_party/licenses/Poppler-COPYING3 third_party/licenses/stb.txt DESTINATION share/licenses/mine)
install(FILES cmake/pdf.cmake cmake/pdf-helper.cmake third_party/recipes/poppler.json third_party/recipes/stb-image.json DESTINATION share/mine/upstream/recipes)
install(FILES src/platform/pdf/main.cpp DESTINATION share/mine/upstream/mine/platform/pdf)
