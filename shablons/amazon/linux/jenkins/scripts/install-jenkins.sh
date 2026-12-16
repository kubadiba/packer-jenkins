#!/usr/bin/env bash
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive

readonly JENKINS_PORT="8080"
readonly JENKINS_WAR_PATH="/usr/share/java/jenkins.war"
readonly JENKINS_REPO_BASE_URL="https://pkg.jenkins.io"
readonly APT_KEYRING_PATH="/etc/apt/keyrings/jenkins-key.asc"
readonly APT_SOURCE_LIST_PATH="/etc/apt/sources.list.d/jenkins.list"
readonly ADOPTIUM_KEYRING_PATH="/etc/apt/keyrings/adoptium.asc"
readonly ADOPTIUM_SOURCE_LIST_PATH="/etc/apt/sources.list.d/adoptium.list"
readonly APT_LOCK_TIMEOUT_SECONDS=120
readonly STARTUP_CHECK_ATTEMPTS=60
readonly STARTUP_CHECK_INTERVAL_SECONDS=2

OS_ID=""
OS_ID_LIKE=""
OS_VERSION_ID=""
OS_VERSION_CODENAME=""

log() {
  echo "==> $*" >&2
}

die() {
  echo "ERROR: $*" >&2
  exit 1
}

load_os_release() {
  source /etc/os-release
  OS_ID="${ID,,}"
  OS_ID_LIKE="${ID_LIKE:-}"
  OS_VERSION_ID="${VERSION_ID:-}"
  OS_VERSION_CODENAME="${VERSION_CODENAME:-}"
}

is_debian_family() {
  [[ "$OS_ID" == "ubuntu" || "$OS_ID" == "debian" || "$OS_ID_LIKE" == *"debian"* ]]
}

is_rhel_family() {
  [[ "$OS_ID" == "rhel" || "$OS_ID" == "almalinux" || "$OS_ID" == "rocky" || "$OS_ID" == "fedora" || "$OS_ID_LIKE" == *"rhel"* || "$OS_ID_LIKE" == *"fedora"* ]]
}

is_suse_family() {
  [[ "$OS_ID" == "sles" || "$OS_ID" == opensuse* || "$OS_ID_LIKE" == *"suse"* ]]
}

apt_get() {
  sudo apt-get \
    -o "DPkg::Lock::Timeout=${APT_LOCK_TIMEOUT_SECONDS}" "$@"
}

discover_jenkins_key_url() {
  local repository="$1"
  local key_url

  log "Using Jenkins signing key for ${repository}"

  key_url="${JENKINS_REPO_BASE_URL}/${repository}/jenkins.io-2026.key"

  if [[ -z "$key_url" ]]; then
    die "Cannot discover Jenkins signing key for ${repository}"
  fi

  echo "$key_url"
}

read_war_manifest_java_version() {
  local war_path="$1"
  local manifest=""
  local field=""
  local version=""

  [[ -f "$war_path" ]] || return 1

  manifest="$(unzip -p "$war_path" META-INF/MANIFEST.MF 2>/dev/null | tr -d '\r')"

  for field in "Minimum-Java-Version" "Build-Jdk-Spec" "Build-Jdk"; do
    version="$(
      printf '%s\n' "$manifest" |
        awk -F': ' -v f="$field" '$1 == f {print $2; exit}' |
        sed -E 's/^1\.//' |
        grep -oE '^[0-9]+' || true
    )"

    if [[ "$version" =~ ^[0-9]+$ ]]; then
      echo "$version"
      return 0
    fi
  done

  return 1
}

detect_required_jdk_version() {
  local war_path="${1:-$JENKINS_WAR_PATH}"
  local version=""

  version="$(read_war_manifest_java_version "$war_path" || true)"

  if [[ -z "$version" ]]; then
    die "Cannot detect required Java version from Jenkins WAR manifest"
  fi

  log "Detected required Java version: ${version}"
  echo "$version"
}

set_java_alternative_if_present() {
  local jdk_version="$1"
  local alternative_command="$2"
  local candidate=""

  command -v "$alternative_command" >/dev/null 2>&1 || return 0

  candidate="$(
    find /usr/lib/jvm /usr/lib64/jvm \
      -maxdepth 5 -type f -name java 2>/dev/null |
      grep -E "/(java|openjdk|jdk|temurin)[^/]*/bin/java$" |
      grep -E "(${jdk_version}|jdk-${jdk_version})" |
      head -n 1 || true
  )"

  if [[ -n "$candidate" ]]; then
    log "Selecting Java alternative: ${candidate}"
    sudo "$alternative_command" --set java "$candidate" || true
  fi
}

install_jenkins_apt_keyring() {
  local tmp_dir
  local key_url
  local key_file
  local fingerprint

  tmp_dir="$(mktemp -d)"
  key_file="${tmp_dir}/jenkins-key.asc"

  key_url="$(discover_jenkins_key_url "debian-stable")"

  log "Downloading Jenkins signing key: ${key_url}"

  if ! curl -fsSL "$key_url" -o "$key_file"; then
    rm -rf "$tmp_dir"
    die "Cannot download Jenkins signing key"
  fi

  if [[ ! -s "$key_file" ]]; then
    rm -rf "$tmp_dir"
    die "Downloaded Jenkins signing key is empty"
  fi

  if ! gpg --show-keys "$key_file" >/dev/null 2>&1; then
    rm -rf "$tmp_dir"
    die "Downloaded Jenkins signing key is invalid"
  fi

  fingerprint="$(gpg --show-keys --with-colons "$key_file" |
    awk -F: '$1 == "fpr" { print $10; exit }')"

  if [[ "$fingerprint" != "5E386EADB55F01504CAE8BCF7198F4B714ABFC68" ]]; then
    rm -rf "$tmp_dir"
    die "Jenkins signing key fingerprint does not match"
  fi

  sudo install -d -m 0755 "$(dirname "$APT_KEYRING_PATH")"

  sudo install -m 0644 "$key_file" "$APT_KEYRING_PATH"

  rm -rf "$tmp_dir"

  log "Jenkins signing key installed successfully"
}

apt_package_has_candidate() {
  local package="$1"
  local candidate=""

  candidate="$(apt-cache policy "$package" 2>/dev/null | awk '/Candidate:/ {print $2; exit}')"
  [[ -n "$candidate" && "$candidate" != "(none)" ]]
}

install_temurin_jre_on_debian() {
  local jdk_version="$1"
  local temurin_package="temurin-${jdk_version}-jre"

  [[ -n "$OS_VERSION_CODENAME" ]] || die "Cannot determine OS codename for Adoptium repository"

  log "Configuring Adoptium repository for ${temurin_package}"

  sudo install -d -m 0755 "$(dirname "$ADOPTIUM_KEYRING_PATH")"
  curl -fsSL "https://packages.adoptium.net/artifactory/api/gpg/key/public" |
    sudo tee "$ADOPTIUM_KEYRING_PATH" >/dev/null

  echo "deb [signed-by=${ADOPTIUM_KEYRING_PATH}] https://packages.adoptium.net/artifactory/deb ${OS_VERSION_CODENAME} main" |
    sudo tee "$ADOPTIUM_SOURCE_LIST_PATH" >/dev/null

  apt_get update

  if ! apt_package_has_candidate "$temurin_package"; then
    die "Required Java package is not available: ${temurin_package}"
  fi

  log "Installing Java: ${temurin_package}"
  apt_get install -y "$temurin_package"
}

install_jdk_on_debian() {
  local jdk_version="$1"
  local package="openjdk-${jdk_version}-jre-headless"

  if apt_package_has_candidate "$package"; then
    log "Installing Java: ${package}"
    apt_get install -y "$package"
    return 0
  fi

  install_temurin_jre_on_debian "$jdk_version"
}

install_on_debian_family() {
  local tmp_dir
  local extracted_dir
  local deb_file
  local jenkins_war
  local jdk_version

  log "Preparing Debian/Ubuntu installation"

  apt_get update

  apt_get install -y \
    ca-certificates \
    curl \
    gnupg \
    fontconfig \
    unzip \
    dpkg-dev

  install_jenkins_apt_keyring

  echo "deb [signed-by=${APT_KEYRING_PATH}] ${JENKINS_REPO_BASE_URL}/debian-stable binary/" |
    sudo tee "$APT_SOURCE_LIST_PATH" >/dev/null

  apt_get update

  tmp_dir="$(mktemp -d)"
  extracted_dir="${tmp_dir}/extracted"

  mkdir -p "$extracted_dir"

  log "Downloading latest Jenkins stable package"

  if ! (cd "$tmp_dir" && apt-get download jenkins); then
    rm -rf "$tmp_dir"
    die "Cannot download Jenkins package"
  fi

  deb_file="$(find "$tmp_dir" -maxdepth 1 -name 'jenkins_*.deb' -print -quit)"

  if [[ -z "$deb_file" ]]; then
    rm -rf "$tmp_dir"
    die "Jenkins Debian package was not downloaded"
  fi

  log "Extracting Jenkins package to inspect Java requirements"

  dpkg-deb -x "$deb_file" "$extracted_dir"

  jenkins_war="${extracted_dir}${JENKINS_WAR_PATH}"

  if [[ ! -f "$jenkins_war" ]]; then
    rm -rf "$tmp_dir"
    die "Jenkins WAR not found inside Debian package"
  fi

  jdk_version="$(detect_required_jdk_version "$jenkins_war")"

  install_jdk_on_debian "$jdk_version"

  rm -rf "$tmp_dir"

  log "Installing Jenkins"

  apt_get install -y --no-install-recommends jenkins

  log "Installed Jenkins package:"
  dpkg-query -W -f='${Version}\n' jenkins
}

install_jenkins_rpm_key() {
  local tmp_dir
  local key_url

  tmp_dir="$(mktemp -d)"

  key_url="$(discover_jenkins_key_url "rpm-stable")"

  log "Importing Jenkins signing key: ${key_url}"

  if ! curl -fsSL "$key_url" -o "${tmp_dir}/jenkins.key"; then
    rm -rf "$tmp_dir"
    die "Cannot download Jenkins RPM signing key"
  fi

  sudo rpm --import "${tmp_dir}/jenkins.key"

  rm -rf "$tmp_dir"
}

install_on_rhel_family() {
  local jdk_version

  log "Preparing RHEL-family installation"

  sudo dnf install -y --allowerasing curl fontconfig unzip

  sudo curl -fsSL \
    "${JENKINS_REPO_BASE_URL}/rpm-stable/jenkins.repo" \
    -o /etc/yum.repos.d/jenkins.repo

  install_jenkins_rpm_key

  sudo dnf -y makecache
  sudo dnf install -y jenkins

  jdk_version="$(detect_required_jdk_version)"

  sudo dnf install -y "java-${jdk_version}-openjdk-headless"

  set_java_alternative_if_present "$jdk_version" alternatives
}

wait_for_zypper() {
  while pgrep -x zypper >/dev/null ||
    pgrep -f '[p]ackagekitd' >/dev/null ||
    pgrep -f '[r]egistercloudguest' >/dev/null ||
    sudo systemctl is-active --quiet guestregister.service 2>/dev/null; do
    sleep 5
  done
}

install_temurin_jre_on_suse() {
  local jdk_version="$1"
  local sles_major="${OS_VERSION_ID%%.*}"
  local arch
  local tmp_dir
  local install_dir="/usr/lib64/jvm/temurin-${jdk_version}-jre"

  arch="$(uname -m)"
  tmp_dir="$(mktemp -d)"

  log "Configuring Adoptium repository for temurin-${jdk_version}-jre"

  if curl -fsSL "https://packages.adoptium.net/artifactory/api/gpg/key/public" -o "${tmp_dir}/adoptium.key"; then
    sudo rpm --import "${tmp_dir}/adoptium.key" || true
  fi

  if sudo zypper --non-interactive --gpg-auto-import-keys addrepo -f \
    "https://packages.adoptium.net/artifactory/rpm/sles/${sles_major}/${arch}" adoptium &&
    sudo zypper --non-interactive --gpg-auto-import-keys refresh adoptium &&
    sudo zypper --non-interactive install -y "temurin-${jdk_version}-jre"; then
    rm -rf "$tmp_dir"
    return 0
  fi

  log "Falling back to Adoptium binary JRE archive for Java ${jdk_version}"

  if ! curl -fsSL \
    "https://api.adoptium.net/v3/binary/latest/${jdk_version}/ga/linux/x64/jre/hotspot/normal/eclipse" \
    -o "${tmp_dir}/temurin-jre.tar.gz"; then
    rm -rf "$tmp_dir"
    die "Cannot download Adoptium JRE ${jdk_version}"
  fi

  sudo mkdir -p "$install_dir"
  sudo tar -xzf "${tmp_dir}/temurin-jre.tar.gz" -C "$install_dir" --strip-components=1
  sudo update-alternatives --install /usr/bin/java java "${install_dir}/bin/java" 2100

  rm -rf "$tmp_dir"
}

install_on_suse_family() {
  local jdk_version

  log "Preparing SUSE installation"

  wait_for_zypper

  sudo zypper --non-interactive install -y \
    curl \
    fontconfig \
    unzip \
    tar \
    gzip

  install_jenkins_rpm_key

  sudo zypper --non-interactive --gpg-auto-import-keys addrepo -f \
    "${JENKINS_REPO_BASE_URL}/opensuse-stable/" jenkins

  sudo zypper --non-interactive --gpg-auto-import-keys refresh

  sudo zypper --non-interactive install -y jenkins

  jdk_version="$(detect_required_jdk_version)"

  if sudo zypper --non-interactive --no-refresh search --match-exact "java-${jdk_version}-openjdk-headless" >/dev/null 2>&1; then
    log "Installing Java: java-${jdk_version}-openjdk-headless"
    sudo zypper --non-interactive install -y "java-${jdk_version}-openjdk-headless"
  elif sudo zypper --non-interactive --no-refresh search --match-exact "java-${jdk_version}-openjdk" >/dev/null 2>&1; then
    log "Installing Java: java-${jdk_version}-openjdk"
    sudo zypper --non-interactive install -y "java-${jdk_version}-openjdk"
  else
    install_temurin_jre_on_suse "$jdk_version"
  fi

  set_java_alternative_if_present "$jdk_version" update-alternatives
}

install_jenkins_for_os() {
  if is_debian_family; then
    install_on_debian_family
  elif is_rhel_family; then
    install_on_rhel_family
  elif is_suse_family; then
    install_on_suse_family
  else
    die "Unsupported Linux distribution: ${OS_ID}"
  fi
}

start_and_verify_jenkins() {
  log "Checking Java installation"

  java -version

  log "Starting Jenkins service"

  sudo systemctl daemon-reload
  sudo systemctl enable jenkins
  sudo systemctl restart jenkins

  local attempt

  for attempt in $(seq 1 "$STARTUP_CHECK_ATTEMPTS"); do
    if sudo systemctl is-active --quiet jenkins &&
      ss -ltn | grep -qE ":${JENKINS_PORT}([[:space:]]|$)"; then

      log "Jenkins is active and listening on port ${JENKINS_PORT}"

      return 0
    fi

    sleep "$STARTUP_CHECK_INTERVAL_SECONDS"
  done

  sudo systemctl status jenkins --no-pager || true
  sudo journalctl -u jenkins -n 50 --no-pager || true

  die "Jenkins did not become ready on port ${JENKINS_PORT}"
}

cleanup_image() {
  log "Cleaning image"

  rm -f "$HOME/.ssh/authorized_keys"
  sudo rm -f /root/.ssh/authorized_keys

  history -c || true
}

main() {
  log "Starting Jenkins installation"

  load_os_release

  log "Detected operating system: ${OS_ID}"

  install_jenkins_for_os

  start_and_verify_jenkins

  cleanup_image

  log "Jenkins installation completed successfully"
}

main "$@"