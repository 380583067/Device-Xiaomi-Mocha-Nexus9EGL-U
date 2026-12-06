#!/usr/bin/env python3
"""从当前工作区重新生成 patches/ 系列：每个源码项目一个补丁。"""
import os
import re
import shutil
import subprocess

ROOT = "/run/media/root/A16/los23"
PDIR = os.path.join(ROOT, "device/xiaomi/mocha/patches")
os.chdir(ROOT)

# 项目 -> (英文主题, 英文正文)
META = {
    "art": ("art: fall back to RWX JIT pages on a kernel without dual mapping",
            "The 3.10 kernel on this board has no support for dual-mapped JIT memory,\nso ART must use RWX pages for the JIT code cache."),
    "build/make": ("build: allow legacy products to drop forced tracing and DeviceAsWebcam",
                   "Do not force persist.traced.enable=1 for every product: traced and\n"
                   "traced_probes then stay resident for the whole uptime (~40 MB on a\n"
                   "2 GB board). The device tree sets the property itself.\n\n"
                   "Also trim DeviceAsWebcam from handheld_system, which this board\n"
                   "cannot build."),
    "build/soong": ("soong: stop the trace/log rotation from exhausting the file quota",
                    "The soong_ui logger rotates trace and log files on every build; on a\n"
                    "tree with a very large number of modules that exhausts the host's\n"
                    "file-removal quota mid-build."),
    "external/libavc": ("libavc: use the plain-C decoder paths on arm32",
                        "The NEON decoder paths corrupt the output on this core (rows 6-7\n"
                        "of every 16-row block), so select the plain-C paths instead and\n"
                        "pin the decoder to -O1 while the codegen bug is isolated."),
    "frameworks/av": ("frameworks/av: fix Codec2 YV12 plane geometry for padded buffers",
                      "The Tegra gralloc allocates padded buffers, so the Codec2 YV12 plane\n"
                      "geometry has to account for the padding or the decoded image is\n"
                      "skewed."),
    "frameworks/native": ("frameworks/native: make SurfaceFlinger work on the Tegra K1 EGL stack",
                          "gpuservice and HWC backpressure tuning, the GraphicBuffer layout\n"
                          "the 2015 gralloc blob needs, RenderEngine lifetime fixes, forced\n"
                          "GPU composition, bounded texture release, and YUV layer conversion."),
    "hardware/broadcom/wlan": ("wlan: keep the bcmdhd HAL alive when called before wlan0 exists",
                               "The framework may call the WiFi HAL before wlan0 is created;\n"
                               "the bcmdhd implementation must tolerate that instead of\n"
                               "aborting."),
    "hardware/interfaces": ("hardware/interfaces: restore the HIDL WiFi interface and fix BT audio",
                            "A15 removed the HIDL WiFi interface definitions this device's\n"
                            "HAL still implements, and the Bluetooth audio HAL needs the SoC\n"
                            "kept awake for the whole A2DP session with a larger software\n"
                            "buffer."),
    "hardware/lineage/interfaces": ("lineage/interfaces: restore the legacy HIDL WiFi HAL",
                                    "A15 removed the HIDL WiFi HAL; this device's bcmdhd blob\n"
                                    "only speaks HIDL, so the service has to come back."),
    "packages/apps/FMRadio": ("FMRadio: fix recording and routing on the Broadcom V4L2 tuner",
                              "Android 15's audio policy refuses the 44.1 kHz stereo PCM16\n"
                              "record configuration, the JNI needs a Broadcom V4L2 branch for\n"
                              "/dev/radio0, and the speaker/headset switch has to reach the\n"
                              "HAL."),
    "packages/modules/adb": ("adbd: fall back to blocking USB I/O without functionfs AIO",
                             "The 3.10 kernel's functionfs has no AIO support, so adbd must\n"
                             "fall back to blocking endpoint I/O or the host never gets past\n"
                             "offline."),
    "packages/modules/Bluetooth": ("Bluetooth: survive a refused SCHED_FIFO and keep A2DP awake",
                                   "The GD stack aborts when the 3.10 kernel refuses SCHED_FIFO,\n"
                                   "and A2DP needs its own wakelock or the stream starves while\n"
                                   "the screen is off."),
    "packages/modules/Connectivity": ("Connectivity: survive a kernel without eBPF",
                                      "The kernel keeps CONFIG_BPF_SYSCALL but routes bpf() back\n"
                                      "to sys_ni_syscall, so every BpfMap user has to tolerate\n"
                                      "ENOSYS instead of aborting, and the netbpfload failures\n"
                                      "must not reboot the device."),
    "packages/modules/NetworkStack": ("NetworkStack: revert the BR03.2 shell command additions",
                                      "Revert the BR13 dump and BR03.2 shell-command changes that\n"
                                      "assume an eBPF-capable kernel."),
    "packages/modules/Wifi": ("Wifi: enable software PNO by default",
                              "Without hardware scan offload a lost network never reconnects by\n"
                              "itself, so default to software PNO."),
    "platform_testing": ("platform_testing: drop the test packages that cannot be built",
                         "The test_package modules reference host test modules that are not\n"
                         "present in this tree (perfetto_trace_processor_shell,\n"
                         "net-tests-utils-host-common), which makes soong reject the whole\n"
                         "module graph. A device build does not need them."),
    "system/core": ("system/core: support devices without cgroup v2 and without freezer",
                    "Reboot must stay fast on legacy kernels, libprocessgroup must create\n"
                    "process groups on the v1 hierarchy, and libcutils has to export the\n"
                    "legacy android_atomic_ symbols the 2014 blobs link against."),
    "system/memory/lmkd": ("lmkd: parse zoneinfo without the per-node stats section",
                           "A 3.10 kernel has no per-node stats section in /proc/zoneinfo, so\n"
                           "the parser skipped everything and lmkd never killed processes\n"
                           "under memory pressure."),
    "system/netd": ("netd: support a kernel without usable eBPF",
                    "netd must not abort when the cgroup BPF programs cannot be set up, and\n"
                    "must keep working with the legacy iptables backend."),
    "system/security": ("keystore: keep the legacy keystore working without eBPF",
                        "The keystore must tolerate a BPF-less kernel instead of failing\n"
                        "every operation."),
    "system/sepolicy": ("sepolicy: adapt the device policy to Android 16's checks",
                        "Android 16 tightened the file/domain attribute checks: system\n"
                        "binaries need system_file_type, vendor binaries vendor_file_type,\n"
                        "data types core_data_file_type, domains executed from /system need\n"
                        "coredomain, and -isolated_app became -isolated_app_all."),
}


def git(proj, *args):
    return subprocess.run(["git", "-C", proj] + list(args), capture_output=True, text=True)


def main():
    status = subprocess.run(["repo", "status"], capture_output=True, text=True).stdout
    projects = sorted({l.split()[1] for l in status.splitlines() if l.startswith("project ")})
    projects = [p for p in projects if p != "device/xiaomi/mocha"]

    made = []
    for proj in projects:
        if not os.path.isdir(os.path.join(ROOT, proj)):
            continue
        diff = git(proj, "diff", "--binary").stdout
        if not diff.strip():
            print(f"跳过(无差异): {proj}")
            continue
        subject, body = META.get(proj, (f"{proj}: adapt to LineageOS 23.2",
                                        "Changes needed to build and run this board on LineageOS 23.2."))
        outdir = os.path.join(PDIR, proj)
        # 清掉旧补丁（含 .pending）
        if os.path.isdir(outdir):
            for f in os.listdir(outdir):
                if f.endswith(".patch") or f.endswith(".patch.pending"):
                    os.unlink(os.path.join(outdir, f))
        os.makedirs(outdir, exist_ok=True)
        slug = re.sub(r"[^A-Za-z0-9]+", "-", subject.split(": ", 1)[-1]).strip("-")[:60].lower()
        path = os.path.join(outdir, f"0001-{slug}.patch")
        header = (
            f"From: mocha <build@local>\n"
            f"Subject: [PATCH] {subject}\n\n"
            + "\n".join((" " + l) if l.strip() else "" for l in body.splitlines())
            + "\n---\n"
        )
        with open(path, "w") as f:
            f.write(header)
            f.write(diff)
        made.append((proj, path))

    print(f"\n生成 {len(made)} 个补丁:")
    for proj, path in made:
        print(" ", os.path.relpath(path, PDIR))


if __name__ == "__main__":
    main()
