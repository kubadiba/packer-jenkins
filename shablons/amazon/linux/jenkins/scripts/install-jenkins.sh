#!/usr/bin/env bash
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive

readonly JENKINS_PORT="8080"
readonly JENKINS_WAR_PATH="/usr/share/java/jenkins.war"
readonly JENKINS_REPO_BASE_URL="https://pkg.jenkins.io"
readonly JENKINS_INSTALL_DOC_URL="https://www.jenkins.io/doc/book/installing/linux/"
readonly APT_KEYRING_PATH="/usr/share/keyrings/jenkins-keyring.asc"
readonly APT_SOURCE_LIST_PATH="/etc/apt/sources.list.d/jenkins.list"
readonly APT_LOCK_TIMEOUT_SECONDS=120
readonly STARTUP_CHECK_ATTEMPTS=60
readonly STARTUP_CHECK_INTERVAL_SECONDS=2

OS_ID=""
OS_ID_LIKE=""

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

  log "Discovering current Jenkins signing key"

  key_url="$(
    curl -fsSL "$JENKINS_INSTALL_DOC_URL" |
      grep -oE "https://pkg\\.jenkins\\.io/${repository}/jenkins\\.io-[0-9]+\\.key" |
      sort -Vu |
      tail -n 1 || true
  )"

  if [[ -z "$key_url" ]]; then
    die "Cannot discover current Jenkins signing key for ${repository}"
  fi

  echo "$key_url"
}

read_war_manifest_java_version() {
  local war_path="$1"
  local version=""

  [[ -f "$war_path" ]] || return 1

  version="$(
    unzip -p "$war_path" META-INF/MANIFEST.MF 2>/dev/null |
      tr -d '\r' |
      awk -F': ' '$1 == "Minimum-Java-Version" {print $2; exit}' |
      sed -E 's/^1\.//' |
      cut -d'.' -f1
  )"

  if [[ "$version" =~ ^[0-9]+$ ]]; then
    echo "$version"
    return 0
  fi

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
      grep -E "/(java|openjdk|jdk)[^/]*/bin/java$" |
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

  tmp_dir="$(mktemp -d)"

  key_url="$(discover_jenkins_key_url "debian-stable")"

  log "Downloading Jenkins signing key: ${key_url}"

  if ! curl -fsSL "$key_url" -o "${tmp_dir}/jenkins.key"; then
    rm -rf "$tmp_dir"
    die "Cannot download Jenkins signing key"
  fi

  gpg --dearmor --yes \
    --output "${tmp_dir}/jenkins.gpg" \
    "${tmp_dir}/jenkins.key"

  sudo install -d -m 0755 "$(dirname "$APT_KEYRING_PATH")"

  sudo install -m 0644 \
    "${tmp_dir}/jenkins.gpg" \
    "$APT_KEYRING_PATH"

  rm -rf "$tmp_dir"
}

install_jdk_on_debian() {
  local jdk_version="$1"
  local package="openjdk-${jdk_version}-jre-headless"

  if ! apt-cache show "$package" >/dev/null 2>&1; then
    die "Required Java package is not available: ${package}"
  fi

  log "Installing Java: ${package}"
  apt_get install -y "$package"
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

  sudo dnf install -y curl fontconfig unzip

  sudo curl -fsSL \
    "${JENKINS_REPO_BASE_URL}/rpm-stable/jenkins.repo"
    -o /etc/yum.repos.d/jenkins.repo

  install_jenkins_rpm_key

  sudo dnf makecache
  sudo dnf install -y jenkins

  jdk_version="$(detect_required_jdk_version)"

  sudo dnf install -y "java-${jdk_version}-openjdk-headless"

  set_java_alternative_if_present "$jdk_version" alternatives
}

wait_for_zypper() {
  while pgrep -x zypper >/dev/null || pgrep -f '[p]ackagekitd' >/dev/null; do
    sleep 5
  done
}

install_on_suse_family() {
  local jdk_version

  log "Preparing SUSE installation"

  wait_for_zypper

  sudo zypper --non-interactive install -y \
    curl \
    fontconfig \
    unzip

  install_jenkins_rpm_key

  sudo zypper --non-interactive addrepo -f \
    "${JENKINS_REPO_BASE_URL}/opensuse-stable/" jenkins

  sudo zypper --non-interactive --gpg-auto-import-keys refresh

  sudo zypper --non-interactive install -y jenkins

  jdk_version="$(detect_required_jdk_version)"

  sudo zypper --non-interactive install -y \
    "java-${jdk_version}-openjdk-headless"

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
