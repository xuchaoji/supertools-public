add_library(sshterm SHARED transport.cpp napi.cpp)
target_compile_features(sshterm PRIVATE cxx_std_17)
target_compile_options(sshterm PRIVATE -fexceptions -fvisibility=hidden)
target_link_libraries(sshterm PRIVATE ssh2_static libcrypto libace_napi.z.so)
