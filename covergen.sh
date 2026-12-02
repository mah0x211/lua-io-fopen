#!/usr/bin/env sh

set -ex

project_dir=$(pwd -P)
mkdir -p ./coverage
lcov -c -d ./src --base-directory "$project_dir" -o coverage/lcov.info.all
lcov --extract coverage/lcov.info.all "$project_dir/src/*" -o coverage/lcov.info
# genhtml -o coverage/html coverage/lcov.info
