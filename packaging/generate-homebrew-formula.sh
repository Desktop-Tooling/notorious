#!/usr/bin/env bash
set -euo pipefail

VER="${1:?version required}"
SUMS_FILE="${2:?SHA256SUMS file required}"

SHA_MAC_ARM=$(awk '/macos-arm64\.zip$/ {print $1}' "$SUMS_FILE" | head -n1 || true)
SHA_LINUX_X64=$(awk '/linux-x64\.zip$/ {print $1}' "$SUMS_FILE" | head -n1 || true)

cat <<EOF
class Notorious < Formula
  desc "Sticky notes, notepad, checklists, and canvas studio"
  homepage "https://github.com/Desktop-Tooling/notorious"
  version "${VER}"
  license "BSL-1.0"

  on_macos do
    if Hardware::CPU.arm? && !"${SHA_MAC_ARM}".empty?
      url "https://github.com/Desktop-Tooling/notorious/releases/download/v${VER}/notorious-${VER}-macos-arm64.zip"
      sha256 "${SHA_MAC_ARM}"
    end
  end

  on_linux do
    if Hardware::CPU.intel? && !"${SHA_LINUX_X64}".empty?
      url "https://github.com/Desktop-Tooling/notorious/releases/download/v${VER}/notorious-${VER}-linux-x64.zip"
      sha256 "${SHA_LINUX_X64}"
    end
  end

  def install
    bin.install "notorious"
    prefix.install "Info.plist" if File.exist?("Info.plist")
    prefix.install "LICENSE" if File.exist?("LICENSE")
    prefix.install "README.adoc" if File.exist?("README.adoc")
  end

  test do
    assert_match "Notorious", shell_output("#{bin}/notorious --version")
  end
end
EOF
