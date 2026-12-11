cmake_minimum_required(VERSION 3.14)
project(launcher LANGUAGES CXX)

# The open-video-enhancer command, a console program that runs the windowed
# application from a terminal and waits for it, see main.cpp.
set(LAUNCHER_NAME "open_video_enhancer_command")
add_executable(${LAUNCHER_NAME} "main.cpp")
apply_standard_settings(${LAUNCHER_NAME})
target_compile_definitions(${LAUNCHER_NAME} PRIVATE "NOMINMAX")
# The install step of the top-level CMakeLists.txt copies it next to the
# application, where it looks for it.
set_target_properties(${LAUNCHER_NAME} PROPERTIES
  OUTPUT_NAME "open-video-enhancer")
