#!/usr/bin/env python3
"""flutter create sonrası AndroidManifest.xml'e izinleri + cleartext ekler.
GitHub Actions'ta çalışır; yereldeyse de çalıştırabilirsin."""
import re
import sys

YOL = "android/app/src/main/AndroidManifest.xml"

IZINLER = """    <uses-permission android:name="android.permission.BLUETOOTH_SCAN" android:usesPermissionFlags="neverForLocation" />
    <uses-permission android:name="android.permission.BLUETOOTH_CONNECT" />
    <uses-permission android:name="android.permission.BLUETOOTH" android:maxSdkVersion="30" />
    <uses-permission android:name="android.permission.BLUETOOTH_ADMIN" android:maxSdkVersion="30" />
    <uses-permission android:name="android.permission.ACCESS_FINE_LOCATION" />
    <uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION" />
    <uses-permission android:name="android.permission.INTERNET" />
    <uses-permission android:name="android.permission.ACCESS_WIFI_STATE" />
    <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE" />
"""

with open(YOL, encoding="utf-8") as f:
    m = f.read()

if "BLUETOOTH_SCAN" not in m:
    m = m.replace("<application", IZINLER + "    <application", 1)

if "usesCleartextTraffic" not in m:
    m = m.replace("<application",
                  '<application android:usesCleartextTraffic="true"', 1)

with open(YOL, "w", encoding="utf-8") as f:
    f.write(m)

print("AndroidManifest.xml güncellendi.")
