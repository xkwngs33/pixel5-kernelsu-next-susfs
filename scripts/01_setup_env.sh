#!/usr/bin/env bash
# ============================================================
# Pixel 5 (redfin) 内核编译环境准备 —— 在 WSL Ubuntu 22.04 内执行
# 用法: ./01_setup_env.sh
# ============================================================
set -euo pipefail

echo "[1/3] 安装系统依赖..."
sudo apt update
sudo apt install -y \
    build-essential flex bison libssl-dev libelf-dev libncurses5-dev \
    gcc-aarch64-linux-gnu git zip unzip python3 openssl curl

echo "[2/3] 安装 repo 工具..."
mkdir -p ~/bin
# 国内网络如果连不上 storage.googleapis.com，改用清华 git-repo 镜像：
#   git clone --depth 1 https://mirrors.tuna.tsinghua.edu.cn/git/git-repo/ ~/bin/git-repo
#   echo 'export PATH="$HOME/bin/git-repo:$PATH"' >> ~/.bashrc
if ! curl -fL https://storage.googleapis.com/git-repo-downloads/repo -o ~/bin/repo; then
    echo "! 下载 repo 失败，尝试清华镜像..."
    git clone --depth 1 https://mirrors.tuna.tsinghua.edu.cn/git/git-repo/ ~/bin/git-repo
    echo 'export PATH="$HOME/bin/git-repo:$PATH"' >> ~/.bashrc
    rm -f ~/bin/repo
else
    chmod a+x ~/bin/repo
fi

echo "[3/3] 配置国内镜像加速（git 请求自动从 googlesource 转到清华 TUNA）..."
git config --global url."https://mirrors.tuna.tsinghua.edu.cn/git/AOSP/".insteadOf "https://android.googlesource.com"

# PATH
grep -qxF 'export PATH="$HOME/bin:$PATH"' ~/.bashrc || echo 'export PATH="$HOME/bin:$PATH"' >> ~/.bashrc

echo
echo "✅ 环境就绪。请执行: source ~/.bashrc"
echo "   然后运行 02_build_stock.sh 开始同步源码并编译。"
