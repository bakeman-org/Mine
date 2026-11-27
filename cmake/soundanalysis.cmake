# SPDX-License-Identifier: MIT
set(MINE_SOUNDANALYSIS_INPUT_DIR "${CMAKE_SOURCE_DIR}/.cache/sources/soundanalysis-yamnet-v1"
  CACHE PATH "Checksum-locked public YAMNet/model inference inputs")
set(MINE_SOUNDANALYSIS_PYTHON "" CACHE FILEPATH "Existing CPython3.11 for private official inference wheels")
if(NOT MINE_SOUNDANALYSIS_PYTHON)
  find_program(_MINE_SOUNDANALYSIS_PYTHON NAMES python3.11 REQUIRED)
  set(MINE_SOUNDANALYSIS_PYTHON "${_MINE_SOUNDANALYSIS_PYTHON}" CACHE FILEPATH "Existing CPython3.11 for private official inference wheels" FORCE)
endif()
execute_process(COMMAND "${MINE_SOUNDANALYSIS_PYTHON}" -B -c
  "import sys,platform;assert sys.version_info[:2]==(3,11) and platform.machine()=='x86_64'"
  RESULT_VARIABLE _mine_sound_python_result)
if(NOT _mine_sound_python_result EQUAL 0)
  message(FATAL_ERROR "SoundAnalysis's locked official wheels require CPython3.11 on x86_64 Linux")
endif()
file(READ "${CMAKE_SOURCE_DIR}/third_party/recipes/soundanalysis-yamnet.json" _mine_sound_recipe)
string(JSON _mine_sound_count LENGTH "${_mine_sound_recipe}" artifacts)
math(EXPR _mine_sound_last "${_mine_sound_count} - 1")
set(MINE_SOUNDANALYSIS_INPUTS)
foreach(_index RANGE 0 ${_mine_sound_last})
  string(JSON _artifact GET "${_mine_sound_recipe}" artifacts ${_index} archive)
  if(NOT EXISTS "${MINE_SOUNDANALYSIS_INPUT_DIR}/${_artifact}")
    message(FATAL_ERROR "Fetch the locked open classifier with python3 tools/fetch_sources.py soundanalysis")
  endif()
  list(APPEND MINE_SOUNDANALYSIS_INPUTS "${MINE_SOUNDANALYSIS_INPUT_DIR}/${_artifact}")
endforeach()
list(APPEND MINE_SOUNDANALYSIS_INPUTS "${MINE_VIDEO_PREFIX}/build-record.json"
  third_party/licenses/YAMNet-Apache-2.0.txt third_party/licenses/NumPy-1.26.4.txt
  third_party/licenses/SoundAnalysis-NOTICE.txt)
set(MINE_SOUNDANALYSIS_ARGS
  --soundanalysis-python "${MINE_SOUNDANALYSIS_PYTHON}"
  --soundanalysis-inputs "${MINE_SOUNDANALYSIS_INPUT_DIR}"
  --soundanalysis-ffmpeg-prefix "${MINE_VIDEO_PREFIX}"
  --soundanalysis-cxx "${CMAKE_CXX_COMPILER}")
# The ordinary runtime-directory install carries weights/private wheels/helper
# and their notices together. The existing companion and FFmpeg rules install
# bin/mine-exec-normalize and lib/mine/video; no old private paths are referenced.
