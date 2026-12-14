cmake_minimum_required(VERSION 3.20)
project(inator-ai-gui LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)

find_package(Qt6 REQUIRED COMPONENTS Widgets)
find_package(OpenSSL REQUIRED)

add_executable(inator-ai-gui
    main_qt.cpp
    ../src/audit.cpp
    ../src/policy_engine.cpp
    ../src/tools.cpp
    ../src/broker.cpp
    ../src/model_voice.cpp
    ../src/config.cpp
)

target_include_directories(inator-ai-gui PRIVATE ../include)
target_link_libraries(inator-ai-gui PRIVATE Qt6::Widgets OpenSSL::Crypto)
