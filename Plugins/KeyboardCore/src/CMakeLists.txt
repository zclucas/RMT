cmake_minimum_required(VERSION 3.20)
project(KeyboardCore LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 23)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

add_library(KeyboardCore SHARED
    KeyboardCore.cpp
    KeyboardCore.hpp
)

target_compile_definitions(KeyboardCore PRIVATE KEYBOARDCORE_EXPORTS)
