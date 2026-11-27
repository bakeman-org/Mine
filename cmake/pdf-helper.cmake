# Build the helper inside Poppler's own project using its native target dependency graph.
function(mine_add_pdf_helper)
  add_executable(mine-pdf-render "${MINE_PDF_HELPER_SOURCE}")
  target_include_directories(mine-pdf-render PRIVATE "${CMAKE_SOURCE_DIR}" "${CMAKE_BINARY_DIR}"
    "${CMAKE_SOURCE_DIR}/cpp" "${CMAKE_BINARY_DIR}/cpp"
    "${CMAKE_SOURCE_DIR}/poppler" "${CMAKE_BINARY_DIR}/poppler")
  target_link_libraries(mine-pdf-render PRIVATE poppler-cpp)
  set_target_properties(mine-pdf-render PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${MINE_PDF_OUTPUT_DIR}")
endfunction()
cmake_language(DEFER CALL mine_add_pdf_helper)
