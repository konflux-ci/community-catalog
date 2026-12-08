#!/usr/bin/env bash
set -eu

# mocks to be injected into task step scripts

function dnf() {
  command -v jq > /dev/null || command dnf install -y jq
}

function curl() {
  echo "Mock curl called with: $*"
  local url=""
  local output=""
  local use_remote_name=false
  
  # Parse arguments to find URL and output file
  while [[ $# -gt 0 ]]; do
    case $1 in
      -o)
        output="$2"
        shift 2
        ;;
      -O)
        use_remote_name=true
        shift
        ;;
      -LO)
        use_remote_name=true
        shift
        ;;
      -L)
        shift
        ;;
      -s)
        shift
        ;;
      http*)
        url="$1"
        shift
        ;;
      *)
        shift
        ;;
    esac
  done
  
  # For -O flag, extract filename from URL
  if [[ "$use_remote_name" == true && -z "$output" ]]; then
    output=$(basename "$url")
  fi
  
  # Mock downloading based on URL patterns
  if [[ "$url" == *"yq"* ]]; then
    # Create a mock yq binary
    echo '#!/bin/bash
echo "yq version 4.50.1"' > "$output"
    chmod +x "$output"
  elif [[ "$url" == *"opm"* ]]; then
    # Create a mock opm binary
    echo '#!/bin/bash
echo "opm version 1.52.0"' > "$output"
    chmod +x "$output"
  elif [[ "$url" == */kubectl ]]; then
    cat > "$output" <<'EOF'
#!/usr/bin/env bash
set -eu

if [[ $# != 8 || $1 != get || $2 != secret || $3 != -n || $5 != -o ||
      $6 != 'jsonpath={.data.\.dockerconfigjson}' || $7 != -- ]]; then
  exit 1
fi
case "$4/$8" in
  default/test-registry-secret|default/invalid-secret)
    config='{"auths":{"registry.example.com":{"auth":"dGVzdHVzZXI6dGVzdHBhc3M="}}}'
    ;;
  default/test-registry-secret-1)
    config='{"auths":{"registry.example.com":{"auth":"dGVzdHVzZXIxOnRlc3RwYXNzMQ=="}}}'
    ;;
  test-namespace/test-registry-secret-2)
    config='{"auths":{"quay.io":{"auth":"dGVzdHVzZXIyOnRlc3RwYXNzMg=="}}}'
    ;;
  *) exit 1 ;;
esac
printf '%s' "$config" | base64 -w 0
if [[ "$8" == invalid-secret ]]; then
  printf '!'
fi
EOF
  fi
}

function chmod() {
  echo "Mock chmod called with: $*"
  # Use real chmod for functionality
  command chmod "$@"
}

function opm() {
  echo "Mock opm called with: $*" >&2
  
  if [[ "$*" == "version" ]]; then
    echo "opm version 1.52.0"
    return 0
  fi
  
  if [[ "$*" == *"render"* ]]; then
    local fbc_image=""
    
    # Parse arguments to find FBC image
    while [[ $# -gt 0 ]]; do
      case $1 in
        --skip-tls-verify)
          shift
          ;;
        render)
          shift
          ;;
        *)
          if [[ "$1" != -* ]]; then
            fbc_image="$1"
          fi
          shift
          ;;
      esac
    done
    
    # Mock different FBC scenarios
    if [[ "$fbc_image" == *"no-images"* ]]; then
      echo '{"schema": "olm.package"}'
    elif [[ "$fbc_image" == */auth-single:* ]]; then
      echo '{"schema":"olm.bundle","relatedImages":[{"image":"registry.example.com/auth-required/image:v1"}]}'
    elif [[ "$fbc_image" == */auth-multiple:* ]]; then
      cat <<'EOF'
{"schema":"olm.bundle","relatedImages":[{"image":"registry.example.com/auth-required/image:v2"}]}
{"schema":"olm.bundle","relatedImages":[{"image":"quay.io/auth-required/image:v2"}]}
EOF
    elif [[ "$fbc_image" == *"unavailable-images"* ]]; then
      cat <<EOF
{"schema": "olm.bundle", "relatedImages": [{"image": "quay.io/unavailable/image:v1.0.0@sha256:abc123"}]}
{"schema": "olm.bundle", "relatedImages": [{"image": "quay.io/unavailable/image2:v1.0.0@sha256:def456"}]}
EOF
    elif [[ "$fbc_image" == *"mirror-test"* ]]; then
      cat <<EOF
{"schema": "olm.bundle", "relatedImages": [{"image": "registry.redhat.io/ubi8/ubi:latest@sha256:abc123"}]}
{"schema": "olm.bundle", "relatedImages": [{"image": "registry.redhat.io/ubi9/ubi:latest@sha256:def456"}]}
EOF
    elif [[ "$fbc_image" == *"partial-mirror"* ]]; then
      cat <<EOF
{"schema": "olm.bundle", "relatedImages": [{"image": "registry.redhat.io/ubi8/ubi:latest@sha256:abc123"}]}
{"schema": "olm.bundle", "relatedImages": [{"image": "quay.io/no-mirror/image:v1.0.0@sha256:def456"}]}
EOF
    else
      # Default successful case
      cat <<EOF
{"schema": "olm.bundle", "relatedImages": [{"image": "quay.io/available/image:v1.0.0@sha256:abc123"}]}
{"schema": "olm.bundle", "relatedImages": [{"image": "quay.io/available/image2:v1.0.0@sha256:def456"}]}
EOF
    fi
  fi
}

function yq() {
  echo "Mock yq called with: $*" >&2
  
  if [[ "$*" == "--version" ]]; then
    echo "yq version 4.50.1"
    return 0
  fi
  
  # Handle IDMS parsing
  if [[ "$*" == *".spec.imageDigestMirrors"* ]]; then
    if [[ "$*" == *".source"* ]]; then
      # Return source repositories (matching the test IDMS content)
      echo "registry.example.com/test"
    elif [[ "$*" == *".mirrors[0]"* ]]; then
      # Return mirror repositories (matching the test IDMS content)
      echo "mirror.example.com/test"
    fi
  fi
}

function skopeo() {
  if [[ "$*" == *"inspect"* ]]; then
    local image=""
    local authfile=""
    local expected_auth

    # Parse arguments to find image and auth parameters
    while [[ $# -gt 0 ]]; do
      case $1 in
        inspect)
          shift
          ;;
        --tls-verify=false)
          shift
          ;;
        --authfile)
          authfile="$2"
          shift 2
          ;;
        --creds)
          echo 'Expected an auth file, not command-line credentials' >&2
          return 1
          ;;
        docker://*)
          image="${1#docker://}"
          shift
          ;;
        *)
          shift
          ;;
      esac
    done
    
    if [[ ! -s "$authfile" || $(stat -c %a -- "$authfile") != 600 ]]; then
      echo 'Expected a nonempty auth file with mode 0600' >&2
      return 1
    fi
    if [[ "$FBC_IMAGE" == */auth-empty:* ]] &&
      ! jq -es '. == [{"auths": {}}]' "$authfile" > /dev/null; then
      echo 'Expected an empty Docker config without Secret references' >&2
      return 1
    fi

    # Mock different image availability scenarios
    if [[ "$image" == *"unavailable"* ]]; then
      echo "Error: failed to find image: unauthorized: authentication required" >&2
      return 1
    elif [[ "$image" == *"auth-required"* ]]; then
      case "$image" in
        registry.example.com/*:v1) expected_auth=dGVzdHVzZXI6dGVzdHBhc3M= ;;
        registry.example.com/*:v2) expected_auth=dGVzdHVzZXIxOnRlc3RwYXNzMQ== ;;
        quay.io/*:v2) expected_auth=dGVzdHVzZXIyOnRlc3RwYXNzMg== ;;
        *) return 1 ;;
      esac
      if ! jq -e --arg registry "${image%%/*}" --arg auth "$expected_auth" \
        '.auths[$registry].auth == $auth' "$authfile" > /dev/null; then
        echo 'Error: unauthorized: authentication required' >&2
        return 1
      fi
      printf '{"Name":"%s","Digest":"sha256:abc123"}\n' "$image"
    elif [[ "$image" == *"mirror.example.com"* ]]; then
      echo '{"Name": "'"$image"'", "Digest": "sha256:abc123"}'
      return 0
    elif [[ "$image" == *"no-mirror"* ]]; then
      echo "Error: failed to find image: not found" >&2
      return 1
    else
      echo '{"Name": "'"$image"'", "Digest": "sha256:abc123"}'
      return 0
    fi
  fi
}

function sleep() {
  echo "Mock sleep called with: $*"
  # Don't actually sleep in tests
}

function timeout() {
  echo "Mock timeout called with: $*"
  # Skip the timeout duration and execute the command
  shift
  "$@"
}

function echo() {
  command echo "$@"
}

function cut() {
  command cut "$@"
}

function sort() {
  command sort "$@"
}

function uniq() {
  command uniq "$@"
}

function mapfile() {
  # mapfile is a bash builtin, not available on all systems
  # Simple implementation for testing
  local array_name="$2"
  eval "$array_name=()"
  while IFS= read -r line; do
    if [[ -n "$line" ]]; then
      eval "$array_name+=('$line')"
    fi
  done
}

function uname() {
  if [[ "$*" == "-m" ]]; then
    # Default to x86_64, but allow override via environment variable for testing
    echo "${MOCK_ARCH:-x86_64}"
  else
    command uname "$@"
  fi
}

function sha256sum() {
  echo "Mock sha256sum called with: $*" >&2
  
  # Check if we're validating a checksum (--check flag)
  if [[ "$*" == *"--check"* ]]; then
    # Read expected checksum and file from stdin
    local check_line
    read -r check_line
    
    # For testing, always return success (checksums match)
    # This allows tests to pass the new checksum validation
    local file=$(echo "$check_line" | awk '{print $2}')
    echo "$file: OK"
    return 0
  else
    # Calculate checksum (for echo -n "$file_content" | sha256sum cases)
    # Return a valid-looking checksum
    echo "abc123def456789012345678901234567890123456789012345678901234567890  -"
  fi
} 
