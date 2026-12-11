#!/usr/bin/env bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

readonly DEFAULT_JDK_VERSION="21"
readonly JENKINS_PORT="8080"
readonly JENKINS_WAR_PATH="/usr/share/java/jenkins.war"
readonly JENKINS_REPO_BASE_URL="https://pkg.jenkins.io"
readonly APT_KEYRING_PATH="/usr/share/keyrings/jenkins-keyring.gpg"
readonly APT_SOURCE_LIST_PATH="/etc/apt/sources.list.d/jenkins.list"
readonly APT_LOCK_TIMEOUT_SECONDS=120
readonly PACKAGE_MANAGER_POLL_INTERVAL_SECONDS=5
readonly STARTUP_CHECK_ATTEMPTS=30
readonly STARTUP_CHECK_INTERVAL_SECONDS=2

log() {
  echo "==> $*"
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
  [[ "$OS_ID" == "rhel" || "$OS_ID" == "almalinux" || "$OS_ID" == "rocky" || "$OS_ID_LIKE" == *"rhel"* ]]
}

is_suse_family() {
  [[ "$OS_ID" == "sles" || "$OS_ID" == opensuse* || "$OS_ID_LIKE" == *"suse"* ]]
}

read_war_manifest_major_version() {
  local field_name="$1"
  [[ -f "$JENKINS_WAR_PATH" ]] || return 0

  unzip -p "$JENKINS_WAR_PATH" META-INF/MANIFEST.MF 2>/dev/null \
    | tr -d '\r' \
    | awk -F': ' -v field="$field_name" '$1 == field {print $2}' \
    | sed -E 's/^1\.//' \
    | cut -d'.' -f1 \
    | grep -E '^[0-9]+$' \
    | head -n 1 || true
}

detect_required_jdk_version() {
  local jdk_version=""

  jdk_version="$(read_war_manifest_major_version "Minimum-Java-Version")"
  if [[ -z "$jdk_version" ]]; then
    jdk_version="$(read_war_manifest_major_version "Build-Jdk-Spec")"
  fi

  if [[ -z "$jdk_version" && -x "$(command -v apt-cache || true)" ]]; then
    jdk_version="$(
      apt-cache show jenkins 2>/dev/null \
        | awk -F': ' '/^Depends:/ {print $2}' \
        | grep -oE 'openjdk-[0-9]+|java[0-9]+' \
        | grep -oE '[0-9]+' \
        | sort -rn \
        | head -n 1 || true
    )"
  fi

  echo "${jdk_version:-$DEFAULT_JDK_VERSION}"
}

set_java_alternative_if_present() {
  local jdk_version="$1"
  local cmd_name="$2"
  local candidate=""

  command -v "$cmd_name" >/dev/null 2>&1 || return 0

  candidate="$(
    find /usr/lib/jvm /usr/lib64/jvm -maxdepth 4 -type f -name java 2>/dev/null \
      | grep -E "(java|openjdk|temurin|jdk)[^/]*-?${jdk_version}" \
      | head -n 1 || true
  )"

  if [[ -n "$candidate" ]]; then
    sudo "$cmd_name" --set java "$candidate" || true
  fi
}

apt_get() {
  sudo apt-get -o DPkg::Lock::Timeout="$APT_LOCK_TIMEOUT_SECONDS" "$@"
}

install_jenkins_apt_keyring() {
  local tmp_dir keyring_tmp gpg_home key_url
  tmp_dir="$(mktemp -d)"
  keyring_tmp="${tmp_dir}/jenkins.gpg"
  gpg_home="${tmp_dir}/gnupg"
  mkdir -p "$gpg_home"
  chmod 700 "$gpg_home"

  sudo install -m 0755 -d "$(dirname "$APT_KEYRING_PATH")"

  for key_url in \
    "${JENKINS_REPO_BASE_URL}/debian-stable/jenkins.io-2023.key" \
    "${JENKINS_REPO_BASE_URL}/debian-stable/jenkins.io.key"; do
    if curl -fsSL "$key_url" | GNUPGHOME="$gpg_home" gpg --dearmor --yes -o "$keyring_tmp" 2>/dev/null && [[ -s "$keyring_tmp" ]]; then
      sudo install -m 0644 "$keyring_tmp" "$APT_KEYRING_PATH"
      rm -rf "$tmp_dir"
      return 0
    fi
  done

  if GNUPGHOME="$gpg_home" gpg --batch --yes --keyserver hkps://keyserver.ubuntu.com --recv-keys "7198F4B714ABFC68" 2>/dev/null \
    && GNUPGHOME="$gpg_home" gpg --batch --yes --export "7198F4B714ABFC68" > "$keyring_tmp" \
    && [[ -s "$keyring_tmp" ]]; then
    sudo install -m 0644 "$keyring_tmp" "$APT_KEYRING_PATH"
    rm -rf "$tmp_dir"
    return 0
  fi

  rm -rf "$tmp_dir"
  return 1
}

install_jdk_on_debian() {
  local jdk_version="$1"
  local pkg="openjdk-${jdk_version}-jre-headless"

  if apt-cache show "$pkg" >/dev/null 2>&1; then
    apt_get install -y "$pkg"
    return 0
  fi

  log "Package ${pkg} not found, falling back to openjdk-${DEFAULT_JDK_VERSION}-jre-headless"
  apt_get install -y "openjdk-${DEFAULT_JDK_VERSION}-jre-headless"
}

install_on_debian_family() {
  apt_get update
  apt_get install -y ca-certificates curl gnupg fontconfig unzip

  install_jenkins_apt_keyring
  echo "deb [signed-by=${APT_KEYRING_PATH}] ${JENKINS_REPO_BASE_URL}/debian-stable binary/" \
    | sudo tee "$APT_SOURCE_LIST_PATH" >/dev/null

  apt_get update
  apt_get install -y --no-install-recommends jenkins

  local jdk_version
  jdk_version="$(detect_required_jdk_version)"
  log "Detected required JDK version: ${jdk_version}"

  install_jdk_on_debian "$jdk_version"
  set_java_alternative_if_present "$jdk_version" update-alternatives
}

install_on_rhel_family() {
  sudo dnf install -y curl fontconfig unzip

  sudo curl -fsSL "${JENKINS_REPO_BASE_URL}/redhat-stable/jenkins.repo" -o /etc/yum.repos.d/jenkins.repo
  sudo rpm --import "${JENKINS_REPO_BASE_URL}/redhat-stable/jenkins.io-2023.key" || true
  sudo dnf makecache

  sudo dnf install -y jenkins

  local jdk_version
  jdk_version="$(detect_required_jdk_version)"
  log "Detected required JDK version: ${jdk_version}"

  sudo dnf install -y "java-${jdk_version}-openjdk-headless"
  set_java_alternative_if_present "$jdk_version" alternatives
}

wait_for_zypper() {
  while pgrep -x zypper >/dev/null || pgrep -f packagekitd >/dev/null; do
    sleep "$PACKAGE_MANAGER_POLL_INTERVAL_SECONDS"
  done
}

install_on_suse_family() {
  wait_for_zypper
  sudo zypper --non-interactive install -y curl fontconfig unzip

  sudo rpm --import "${JENKINS_REPO_BASE_URL}/opensuse-stable/jenkins.io-2023.key" || true
  sudo zypper --non-interactive addrepo -f "${JENKINS_REPO_BASE_URL}/opensuse-stable/" jenkins
  sudo zypper --non-interactive --gpg-auto-import-keys refresh
  sudo zypper --non-interactive install -y jenkins

  local jdk_version
  jdk_version="$(detect_required_jdk_version)"
  log "Detected required JDK version: ${jdk_version}"

  sudo zypper --non-interactive install -y "java-${jdk_version}-openjdk-headless"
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
    die "Unsupported OS: ${OS_ID}"
  fi
}

start_and_verify_jenkins() {
  java -version || true
  sudo systemctl daemon-reload
  sudo systemctl enable jenkins
  sudo systemctl restart jenkins

  local attempt
  for attempt in $(seq 1 "$STARTUP_CHECK_ATTEMPTS"); do
    if systemctl is-active --quiet jenkins && ss -tln | grep -q ":${JENKINS_PORT} "; then
      log "Jenkins is active and listening on port ${JENKINS_PORT}"
      return 0
    fi
    sleep "$STARTUP_CHECK_INTERVAL_SECONDS"
  done

  die "Jenkins did not become ready on port ${JENKINS_PORT}"
}

cleanup_image() {
  rm -f ~/.ssh/authorized_keys
  sudo rm -f /root/.ssh/authorized_keys
  history -c || true
}

main() {
  load_os_release
  install_jenkins_for_os
  start_and_verify_jenkins
  cleanup_image
}

main "$@"
