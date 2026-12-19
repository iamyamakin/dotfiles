# Gem binaries (pod, xcodeproj, ...). Homebrew keeps ruby keg-only and does not link
# them, so they are unreachable without this. The path to ruby itself is already
# exported from .zprofile, so only the gems bindir belongs here.
# The glob keeps this independent of the gem API version, and (N) makes it expand to
# nothing — rather than erroring — when ruby is not installed.
path=($HOMEBREW_PREFIX/lib/ruby/gems/*/bin(N) $path)
