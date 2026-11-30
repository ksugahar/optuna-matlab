cmake_minimum_required(VERSION 3.20)
project(radia_optuna_kernels LANGUAGES CXX)
if(NOT WIN32 OR NOT CMAKE_SIZEOF_VOID_P EQUAL 8)
  message(FATAL_ERROR "optuna-matlab builds the Windows x64 MATLAB MEX only")
endif()
if(NOT MSVC OR NOT MSVC_VERSION EQUAL 1944)
  message(FATAL_ERROR "Windows MSVC 14.44 baseline required")
endif()
set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)
set(CMAKE_MSVC_RUNTIME_LIBRARY MultiThreadedDLL)
find_package(OpenMP REQUIRED COMPONENTS CXX)
find_package(Matlab REQUIRED COMPONENTS MX_LIBRARY)

add_library(optuna_kernels STATIC native/optuna_kernels.cpp)
target_compile_options(optuna_kernels PRIVATE /fp:precise)
target_link_libraries(optuna_kernels PUBLIC OpenMP::OpenMP_CXX)
target_include_directories(optuna_kernels PUBLIC native)
file(GENERATE OUTPUT "${CMAKE_BINARY_DIR}/object-list.txt"
  CONTENT "$<TARGET_OBJECTS:optuna_kernels>\n")

matlab_add_mex(NAME optuna_mex SRC native/optuna_mex.cpp LINK_TO optuna_kernels R2018a)
target_compile_definitions(optuna_mex PRIVATE NOMINMAX
  _CRT_SECURE_NO_DEPRECATE _SCL_SECURE_NO_DEPRECATE _SECURE_SCL=0)
target_compile_options(optuna_mex PRIVATE /Zp8 /GR /W3 /EHs /MD /O2 /Oy- /openmp)
set_target_properties(optuna_mex PROPERTIES
  RUNTIME_OUTPUT_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/matlab"
  LIBRARY_OUTPUT_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/matlab")
