#!/usr/bin/env bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

readonly DEFAULT_JDK_VERSION="21"
readonly JENKINS_PORT="8080"
readonly JENKINS_WAR_PATH="/usr/share/java/jenkins.war"
readonly JENKINS_REPO_BASE_URL="https://pkg.jenkins.io"
readonly JENKINS_REPO_KEY_NAME="jenkins.io-2023.key"
readonly JENKINS_GPG_KEY_ID="7198F4B714ABFC68"
readonly APT_KEYRING_PATH="/usr/share/keyrings/jenkins-keyring.gpg"
readonly APT_SOURCE_LIST_PATH="/etc/apt/sources.list.d/jenkins.list"

ensure_jenkins_apt_keyring() {
  sudo install -m 0755 -d "$(dirname "${APT_KEYRING_PATH}")"
  curl -fsSL "${JENKINS_REPO_BASE_URL}/debian-stable/${JENKINS_REPO_KEY_NAME}" \
    | sudo gpg --dearmor --yes -o "${APT_KEYRING_PATH}"
  if ! gpg --show-keys "${APT_KEYRING_PATH}" 2>/dev/null | grep -q "${JENKINS_GPG_KEY_ID}"; then
    sudo gpg --batch --yes --keyserver keyserver.ubuntu.com --recv-keys "${JENKINS_GPG_KEY_ID}" || true
    sudo gpg --batch --yes --export "${JENKINS_GPG_KEY_ID}" | sudo tee "${APT_KEYRING_PATH}" >/dev/null
  fi
}
readonly APT_LOCK_TIMEOUT_SECONDS=120
readonly PACKAGE_MANAGER_POLL_INTERVAL_SECONDS=5
readonly STARTUP_CHECK_ATTEMPTS=30
readonly STARTUP_CHECK_INTERVAL_SECONDS=2


log() {
  echo "==> $*"
}

die() {
  echo "ПОМИЛКА: $*" >&2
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

  unzip -p "$JENKINS_WAR_PATH" META-INF/MANIFEST.MF 2>/dev/null \
    | tr -d '\r' \
    | awk -F': ' -v field="$field_name" '$1 == field {print $2}' \
    | cut -d'.' -f1 \
    || true
}

detect_required_jdk_from_war() {
  local jdk_version=""

  if [[ -f "$JENKINS_WAR_PATH" ]]; then
    jdk_version=$(read_war_manifest_major_version "Minimum-Java-Version")

    if [[ -z "$jdk_version" ]]; then
      jdk_version=$(read_war_manifest_major_version "Build-Jdk-Spec")
    fi
  fi

  echo "${jdk_version:-$DEFAULT_JDK_VERSION}"
}

set_default_java() {
  local jdk_version="$1"
  local alternatives_command="$2"
  shift 2
  local search_directories=("$@")
  local java_binary

  java_binary=$(
    find "${search_directories[@]}" -maxdepth 3 -type f -name java 2>/dev/null \
      | grep "java-${jdk_version}" \
      | head -n 1 \
      || true
  )

  if [[ -n "$java_binary" ]]; then
    sudo "$alternatives_command" --set java "$java_binary" || true
  fi
}


apt_get() {
  sudo apt-get -o DPkg::Lock::Timeout="$APT_LOCK_TIMEOUT_SECONDS" "$@"
}

add_jenkins_apt_repository() {
  sudo install -m 0755 -d "$(dirname "$APT_KEYRING_PATH")"

  curl -fsSL "${JENKINS_REPO_BASE_URL}/debian-stable/${JENKINS_REPO_KEY_NAME}" \
    | sudo tee "$APT_KEYRING_PATH" > /dev/null

  echo "deb [signed-by=${APT_KEYRING_PATH}] ${JENKINS_REPO_BASE_URL}/debian-stable binary/" \
    | sudo tee "$APT_SOURCE_LIST_PATH" > /dev/null
}

list_jdk_versions_required_by_jenkins() {
  apt-cache show jenkins \
    | awk -F': ' '/^Depends:/ {print $2}' \
    | grep -oE 'java[0-9]+' \
    | sed 's/java//' \
    | sort -rn \
    | uniq \
    || true
}

pick_newest_jdk_available_in_apt() {
  local jdk_version

  for jdk_version in $(list_jdk_versions_required_by_jenkins); do
    if apt-cache show "openjdk-${jdk_version}-jre-headless" >/dev/null 2>&1; then
      echo "$jdk_version"
      return
    fi
  done

  echo "$DEFAULT_JDK_VERSION"
}

install_on_debian_family() {
  apt_get update
  apt_get install -y ca-certificates curl gnupg fontconfig unzip

  add_jenkins_apt_repository
  apt_get update

  local jdk_version
  jdk_version=$(pick_newest_jdk_available_in_apt)
  log "Detected required JDK version: ${jdk_version}"

  apt_get install -y "openjdk-${jdk_version}-jre-headless" jenkins
}


add_jenkins_dnf_repository() {
  sudo curl -fsSL "${JENKINS_REPO_BASE_URL}/redhat-stable/jenkins.repo" -o /etc/yum.repos.d/jenkins.repo
  sudo rpm --import "${JENKINS_REPO_BASE_URL}/redhat-stable/${JENKINS_REPO_KEY_NAME}"
  sudo dnf makecache
}

install_on_rhel_family() {
  sudo dnf install -y curl fontconfig unzip

  add_jenkins_dnf_repository
  sudo dnf install -y jenkins

  local jdk_version
  jdk_version=$(detect_required_jdk_from_war)
  log "Detected required JDK version: ${jdk_version}"

  sudo dnf install -y "java-${jdk_version}-openjdk-headless"
  set_default_java "$jdk_version" alternatives /usr/lib/jvm
}


wait_until_zypper_is_free() {
  while pgrep -x zypper >/dev/null || pgrep -f packagekitd >/dev/null; do
    sleep "$PACKAGE_MANAGER_POLL_INTERVAL_SECONDS"
  done
}

zypper_non_interactive() {
  sudo zypper --non-interactive "$@"
}

add_jenkins_zypper_repository() {
  sudo rpm --import "${JENKINS_REPO_BASE_URL}/opensuse-stable/${JENKINS_REPO_KEY_NAME}"
  zypper_non_interactive addrepo -f "${JENKINS_REPO_BASE_URL}/opensuse-stable/" jenkins
  zypper_non_interactive --gpg-auto-import-keys refresh
}

install_on_suse_family() {
  wait_until_zypper_is_free

  zypper_non_interactive install -y curl fontconfig unzip

  add_jenkins_zypper_repository
  zypper_non_interactive install -y jenkins

  local jdk_version
  jdk_version=$(detect_required_jdk_from_war)
  log "Detected required JDK version: ${jdk_version}"

  zypper_non_interactive install -y "java-${jdk_version}-openjdk-headless"
  set_default_java "$jdk_version" update-alternatives /usr/lib64/jvm /usr/lib/jvm
}


install_jenkins_for_current_os() {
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

start_jenkins_service() {
  java -version
  sudo systemctl daemon-reload
  sudo systemctl enable jenkins
  sudo systemctl restart jenkins
}

is_jenkins_ready() {
  systemctl is-active --quiet jenkins && ss -tln | grep -q ":${JENKINS_PORT} "
}

wait_until_jenkins_is_ready() {
  local attempt

  for attempt in $(seq 1 "$STARTUP_CHECK_ATTEMPTS"); do
    if is_jenkins_ready; then
      log "Jenkins is active and listening on port ${JENKINS_PORT}"
      break
    fi
    sleep "$STARTUP_CHECK_INTERVAL_SECONDS"
  done

  systemctl is-active --quiet jenkins || die "Jenkins не запустився"
}

remove_ssh_authorized_keys_and_shell_history() {
  rm -f ~/.ssh/authorized_keys
  sudo rm -f /root/.ssh/authorized_keys
  history -c || true
}


main() {
  load_os_release
  install_jenkins_for_current_os
  start_jenkins_service
  wait_until_jenkins_is_ready
  remove_ssh_authorized_keys_and_shell_history
}

main "$@"