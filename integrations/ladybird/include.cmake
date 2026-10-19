# Loaded by CMAKE_PROJECT_INCLUDE in Ladybird's root project. Defer until its
# targets exist; keep the upstream checkout unmodified.
if(PROJECT_NAME STREQUAL "ladybird" AND CMAKE_CURRENT_SOURCE_DIR STREQUAL CMAKE_SOURCE_DIR)
    cmake_language(DEFER CALL include "${BRODER_LADYBIRD_BRIDGE}/CMakeLists.txt")
endif()
