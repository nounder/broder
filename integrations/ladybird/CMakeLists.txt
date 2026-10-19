if(NOT APPLE OR NOT TARGET ladybird_impl OR NOT LADYBIRD_GUI_FRAMEWORK STREQUAL "AppKit")
    message(FATAL_ERROR "Broder requires the pinned Ladybird AppKit build")
endif()
add_library(broder_ladybird SHARED "${CMAKE_CURRENT_LIST_DIR}/bridge.mm")
target_compile_features(broder_ladybird PRIVATE cxx_std_23)
target_compile_options(broder_ladybird PRIVATE -fobjc-arc)
target_link_libraries(broder_ladybird PRIVATE ladybird_impl)
set_target_properties(broder_ladybird PROPERTIES
    LIBRARY_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/broder"
    # CMake also adds the linked vcpkg library directories. The copies inside
    # Ladybird.app use @executable_path and cannot be loaded into Broder.
    BUILD_RPATH "${CMAKE_BINARY_DIR}/lib"
)
