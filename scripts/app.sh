# What the shared scripts (check.sh, release.sh, shared.sh) need to know about Sammy.
APP=Sammy
# Tests check.sh leaves out.
SKIP_TESTS=()
# Runs before the build; return 1 to stop the check.
before_check() { :; }
