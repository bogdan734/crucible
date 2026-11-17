# The bridge between Crucible and Project Chrono's vehicles (BSD-3), built by scripts/build-vehicle against the Chrono that
# vendor/chrono/install holds.
cmake_minimum_required(VERSION 3.18)
project(crucible_vehicle CXX)
set(CMAKE_CXX_STANDARD 17)
find_package(Chrono COMPONENTS Vehicle CONFIG REQUIRED)
add_executable(crucible_vehicle crucible_vehicle.cpp)
target_compile_definitions(crucible_vehicle PRIVATE "CHRONO_DATA_DIR=\"${CHRONO_DATA_DIR}\"")
target_link_libraries(crucible_vehicle PRIVATE ${CHRONO_TARGETS})
set_target_properties(crucible_vehicle PROPERTIES BUILD_RPATH "${CHRONO_INSTALL_DIR}/lib;${Chrono_DIR}/../..")
