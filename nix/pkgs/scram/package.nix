{ lib
, stdenv
, fetchFromGitHub
, cmake
, pkg-config
, boost
, libxml2
}:

stdenv.mkDerivation rec {
  pname = "scram";
  version = "0.16.2";

  src = fetchFromGitHub {
    owner = "rakhimov";
    repo = "scram";
    rev = version;
    hash = "sha256-HXYNHtC/A7WuReZq7lDd+v5+reZ5giXEzZ30MfyXCzY=";
  };

  nativeBuildInputs = [
    cmake
    pkg-config
  ];

  buildInputs = [
    boost
    libxml2
  ];

  # Boost 1.89 removed the compiled boost_system stub (it is header-only) and
  # dropped internal BOOST_THROW_EXCEPTION_CURRENT_FUNCTION / legacy copy_option.
  # GCC 14+ also no longer transitively includes <cstdint>.
  postPatch = ''
    sed -i -E \
      -e '/find_package\s*\(\s*Boost/,/\)/ s/\bsystem\b//g' \
      -e '/add_subdirectory\s*\(\s*(gui|tests)\s*\)/d' \
      CMakeLists.txt
    find . -name CMakeLists.txt -exec sed -i -E \
      -e 's/Boost::system//g' \
      -e 's/\$\{Boost_SYSTEM_LIBRARY\}//g' \
      {} +
    sed -i '1i #include <boost/current_function.hpp>' src/error.h
    substituteInPlace src/error.h \
      --replace-fail "BOOST_THROW_EXCEPTION_CURRENT_FUNCTION" "BOOST_CURRENT_FUNCTION"
    find src -type f \( -name '*.h' -o -name '*.cc' \) -exec sed -i -E \
      -e 's/copy_option::overwrite_if_exists/copy_options::overwrite_existing/g' \
      -e 's/filesystem::copy_option\b/filesystem::copy_options/g' \
      -e 's/\bxmlErrorPtr\b/const xmlError*/g' \
      {} +
  '';

  env.NIX_CFLAGS_COMPILE = "-include cstdint";

  cmakeFlags = [
    "-DBUILD_TESTS=OFF"
    "-DBUILD_TESTING=OFF"
    "-DWITH_GUI=OFF"
    "-DCMAKE_POLICY_VERSION_MINIMUM=3.5"
  ];

  meta = with lib; {
    description = "Probabilistic risk analysis (PRA) tool supporting Open-PSA fault trees and event trees";
    homepage = "https://scram-pra.org/";
    license = licenses.gpl3Plus;
    platforms = platforms.linux;
    mainProgram = "scram";
  };
}
