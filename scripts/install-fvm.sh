#!/usr/bin/env bash

# FVM's GitHub repository, used to resolve the latest release and download it.
FVM_REPO=btwld/fvm

# Retry transient network and server errors, and fail on HTTP errors.
CURL_OPTS=(--fail --silent --show-error --location --retry 5 --retry-delay 5 --retry-all-errors)

# Print the tag of the latest FVM release. The github.com redirect is tried
# first since it is not subject to the unauthenticated REST API rate limit
# (60 requests per hour per IP), which shared CI runners regularly exhaust.
latest_fvm_version() {
  local url tag
  url=$(curl "${CURL_OPTS[@]}" --head --output /dev/null --write-out '%{url_effective}' \
    "https://github.com/$FVM_REPO/releases/latest") && tag="${url##*/tag/}"
  if [ -n "$tag" ] && [ "$tag" != "$url" ]; then
    echo "$tag"
    return
  fi
  curl "${CURL_OPTS[@]}" "https://api.github.com/repos/$FVM_REPO/releases/latest" |
    grep '"tag_name":' | sed -E 's/.*"([^"]+)".*/\1/'
}

# Function to log messages with date and time
log_message() {
    echo -e "$1"
}

# Detect OS and architecture
OS="$(uname -s)"
ARCH="$(uname -m)"

# Map to FVM naming
case "$OS" in
  Linux*)  OS='linux' ;;
  Darwin*) OS='macos' ;;
  *)       log_message "Unsupported OS"; exit 1 ;;
esac

case "$ARCH" in
  x86_64)  ARCH='x64' ;;
  arm64|aarch64)   ARCH='arm64' ;;
  armv7l)  ARCH='arm' ;;
  riscv64)  ARCH='riscv64' ;;
  *)       log_message "Unsupported architecture"; exit 1 ;;
esac

# Terminal colors setup
Color_Off='\033[0m'       # Reset
Green='\033[0;32m'        # Green
Red='\033[0;31m'          

success() {
    log_message "${Green}$1${Color_Off}"
}

error() {
    log_message "${Red}error: $1${Color_Off}" >&2
    exit 1
}

# Log detected OS and architecture
log_message "Detected OS: $OS"
log_message "Detected Architecture: $ARCH"

# Check for curl
if ! command -v curl &> /dev/null; then
    error "curl is required but not installed."
fi

# Get installed FVM version if exists
INSTALLED_FVM_VERSION=""
if command -v fvm &> /dev/null; then
    INSTALLED_FVM_VERSION=$(fvm --version 2>&1) || error "Failed to fetch installed FVM version."
fi

# Define the URL of the FVM binary
if [ -z "$1" ]; then
  FVM_VERSION=$(latest_fvm_version)
  if [ -z "$FVM_VERSION" ]; then
      error "Failed to fetch latest FVM version."
  fi
else
  FVM_VERSION="$1"
fi

log_message "Installing FVM version $FVM_VERSION."

# Setup installation directory and symlink
FVM_DIR="$HOME/.fvm_flutter"
FMV_DIR_BIN="$FVM_DIR/bin"
SYMLINK_TARGET="/usr/local/bin/fvm"


# Create FVM directory if it doesn't exist
mkdir -p "$FVM_DIR" || error "Failed to create FVM directory: $FVM_DIR."

# Check if FVM_DIR exists, and if it does delete it
if [ -d "$FMV_DIR_BIN" ]; then
    log_message "FVM bin directory already exists. Removing it."
    if ! rm -rf "$FMV_DIR_BIN"; then
        error "Failed to remove existing FVM directory: $FMV_DIR_BIN."
    fi
fi

# Download FVM, or use the release tarball from FVM_TARBALL_CACHE when that
# directory has it (CI restores it there).
TARBALL="fvm-$FVM_VERSION-$OS-$ARCH.tar.gz"
if [ -n "$FVM_TARBALL_CACHE" ] && [ -f "$FVM_TARBALL_CACHE/$TARBALL" ]; then
    log_message "Using cached $FVM_TARBALL_CACHE/$TARBALL."
    if ! cp "$FVM_TARBALL_CACHE/$TARBALL" fvm.tar.gz; then
        error "Failed to copy the cached FVM tarball."
    fi
else
    URL="https://github.com/$FVM_REPO/releases/download/$FVM_VERSION/$TARBALL"
    if ! curl "${CURL_OPTS[@]}" "$URL" -o fvm.tar.gz; then
        error "Download failed. Check your internet connection and URL: $URL"
    fi
fi


# Extract binary to the new location
if ! tar xzf fvm.tar.gz -C "$FVM_DIR" 2>&1; then
    error "Extraction failed. Check permissions and tar.gz file integrity."
fi

# Cleanup
if ! rm -f fvm.tar.gz; then
    error "Failed to cleanup"
fi

# Rename FVM_DIR/fvm to FVM_DIR/bin
if ! mv "$FVM_DIR/fvm" "$FMV_DIR_BIN"; then
    error "Failed to move fvm to bin directory."
fi

# Create a symlink. This needs write access to the parent directory, which an
# unprivileged user does not have, so fall back to sudo and then to leaving the
# binary in place. Callers that cannot write the symlink are expected to add
# $FMV_DIR_BIN to their PATH themselves.
if ln -sf "$FMV_DIR_BIN/fvm" "$SYMLINK_TARGET" 2>/dev/null; then
    log_message "Linked $SYMLINK_TARGET."
elif command -v sudo &> /dev/null && sudo -n ln -sf "$FMV_DIR_BIN/fvm" "$SYMLINK_TARGET" 2>/dev/null; then
    log_message "Linked $SYMLINK_TARGET (required sudo)."
else
    log_message "Could not link $SYMLINK_TARGET, add $FMV_DIR_BIN to your PATH instead."
fi

# Verify installation, preferring the just-installed binary over any other fvm
# that may already be on the PATH.
if ! "$FMV_DIR_BIN/fvm" --version &> /dev/null; then
    error "Installation verification failed. FVM failed to execute."
fi

INSTALLED_FVM_VERSION=$("$FMV_DIR_BIN/fvm" --version 2>&1) || error "Failed to verify installed FVM version."
success "FVM $INSTALLED_FVM_VERSION installed successfully."
