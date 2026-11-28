cmake_minimum_required(VERSION 3.22.1)
project(hsinui CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_FLAGS "${CMAKE_CXX_FLAGS} -O2 -fvisibility=hidden -ffunction-sections -fdata-sections -fno-exceptions -fno-rtti")

file(GLOB HS_ENGINE ${CMAKE_CURRENT_SOURCE_DIR}/engine/*.cpp)
file(GLOB HS_APP ${CMAKE_CURRENT_SOURCE_DIR}/app/*.cpp)

add_library(hsinui SHARED android/jni_bridge.cpp ${HS_ENGINE} ${HS_APP})
target_link_libraries(hsinui GLESv3 EGL android log -Wl,--gc-sections)
