# Insta360 Luna Helper

## 中文简介

这是一个面向 macOS 的 `Insta360 / Luna Ultra` 预览与下载工具。
它会先连接相机的 `192.168.42.1:6666` 授权口，再读取相机内置存储里的媒体目录，支持缩略图浏览、单选/多选、空格预览、方向键切换媒体，以及批量下载。

## English

This is a macOS app for browsing and downloading media from `Insta360 / Luna Ultra`.
It connects to the camera authorization port at `192.168.42.1:6666`, reads the media directory on the camera storage, and supports thumbnail browsing, single/multi selection, spacebar preview, arrow-key navigation, and batch downloads.

## 当前能力

- 连接 `192.168.42.1:6666` 建立 Luna 授权会话
- 读取 `/storage_internal/DCIM/Camera01/` 目录
- 把 `MP4/LRV` 聚合成素材项
- 双击素材后在应用内直接预览
- 预览时支持 `LRV / MP4` 切换
- 下载原片，支持 `.part` 断点续传

## 运行

```bash
swift run LunaHelperApp
```

## 打包 `.app`

```bash
zsh scripts/package-app.sh
```

产物会放到 `dist/LunaHelperApp.app`。

## 测试

```bash
swift test
```
