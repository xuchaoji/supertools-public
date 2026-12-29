# Official release, https://libssh2.org/download/libssh2-1.11.1.tar.gz
# Keep builds offline. Only compile the upstream OpenSSL source set, not examples/tests.
set(archive "${CMAKE_CURRENT_SOURCE_DIR}/libssh2-1.11.1.tar.gz")
file(SHA256 "${archive}" digest)
if(NOT digest STREQUAL "d9ec76cbe34db98eec3539fe2c899d26b0c837cb3eb466a56b0f109cabf658f7")
  message(FATAL_ERROR "Unexpected libssh2 release archive")
endif()
set(root "${CMAKE_CURRENT_BINARY_DIR}/libssh2-1.11.1")
execute_process(COMMAND ${CMAKE_COMMAND} -E tar xzf "${archive}"
  WORKING_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}" RESULT_VARIABLE rc)
if(NOT rc EQUAL 0)
  message(FATAL_ERROR "Cannot unpack libssh2")
endif()
foreach(feature UNISTD_H INTTYPES_H SYS_SELECT_H SYS_UIO_H SYS_SOCKET_H SYS_IOCTL_H
  SYS_TIME_H SYS_UN_H ARPA_INET_H NETINET_IN_H GETTIMEOFDAY STRTOLL SNPRINTF POLL SELECT O_NONBLOCK FIONBIO)
  set(HAVE_${feature} 1)
endforeach()
configure_file("${root}/src/libssh2_config_cmake.h.in" libssh2_config.h)
set(sources)
foreach(unit agent bcrypt_pbkdf channel comp chacha cipher-chachapoly crypt crypto global hostkey
  keepalive kex knownhost mac misc packet pem poly1305 publickey scp session sftp transport userauth
  userauth_kbd_packet version)
  list(APPEND sources "${root}/src/${unit}.c")
endforeach()
add_library(ssh2_static STATIC ${sources})
set_target_properties(ssh2_static PROPERTIES POSITION_INDEPENDENT_CODE ON C_VISIBILITY_PRESET hidden)
target_include_directories(ssh2_static PUBLIC "${root}/include" PRIVATE "${CMAKE_CURRENT_BINARY_DIR}" "${root}/src")
target_compile_definitions(ssh2_static PRIVATE HAVE_CONFIG_H LIBSSH2_OPENSSL LIBSSH2_LIBRARY)
target_link_libraries(ssh2_static PUBLIC libcrypto)
