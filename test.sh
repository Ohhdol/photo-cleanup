#!/bin/zsh
# Runs the tests with only the Command Line Tools installed (no Xcode needed).
cd "${0:A:h}"
F=/Library/Developer/CommandLineTools/Library/Developer
exec swift test --disable-xctest -Xswiftc -F$F/Frameworks -Xlinker -F$F/Frameworks -Xlinker -rpath -Xlinker $F/Frameworks -Xlinker -rpath -Xlinker $F/usr/lib "$@"
