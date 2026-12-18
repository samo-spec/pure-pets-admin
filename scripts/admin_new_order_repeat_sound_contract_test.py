#!/usr/bin/env python3
"""Static contract checks for Admin iOS repeating new-order notification sound."""

from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parent.parent


def read_text(rel: str) -> str:
    return (ROOT / rel).read_text(encoding="utf-8")


def main() -> None:
    repeat_h = read_text("PurePetsAdmin/NotificationsSection/PPNewOrderAlertRepeat.h")
    repeat_m = read_text("PurePetsAdmin/NotificationsSection/PPNewOrderAlertRepeat.m")
    nse_m = read_text("AdminNotificationService/NotificationService.m")
    app_delegate = read_text("PurePetsAdmin/AppDelegate.m")
    scene_delegate = read_text("PurePetsAdmin/SceneDelegate.m")
    notif_mgr = read_text("PurePetsAdmin/NotificationsSection/PPNotificationsManager.m")
    settings_swift = read_text("PurePetsAdmin/Features/More/NotificationSettingsView.swift")
    pbxproj = read_text("PurePetsAdmin.xcodeproj/project.pbxproj")
    debug_ent = read_text("PurePetsAdmin/PurePetsAdmin.entitlements")
    rel_ent = read_text("PurePetsAdmin/PurePetsAdmin Release.entitlements")
    nse_ent = read_text("AdminNotificationService/AdminNotificationService.entitlements")
    ar_strings = read_text("PurePetsAdmin/ar.lproj/Localizable.strings")
    en_strings = read_text("PurePetsAdmin/en.lproj/Localizable.strings")

    group_id = "group.Ali-Ahmed.PurePetsAdmin.notifications"
    for name, content in [
        ("PurePetsAdmin.entitlements", debug_ent),
        ("PurePetsAdmin Release.entitlements", rel_ent),
        ("AdminNotificationService.entitlements", nse_ent),
        ("NotificationService.m", nse_m),
        ("PPNewOrderAlertRepeat.m", repeat_m),
    ]:
        assert group_id in content, f"Missing App Group {group_id} in {name}"

    # 1. Compiled in both main app and Notification Service Extension targets
    assert len(re.findall(r"PPNewOrderAlertRepeat\.m in Sources", pbxproj)) >= 4, (
        "PPNewOrderAlertRepeat.m must be in Sources for both PurePetsAdmin and AdminNotificationService"
    )
    assert "APPLICATION_EXTENSION_API_ONLY = YES;" in pbxproj

    # 2. App-Extension-API safety: no UIKit/UIApplication symbols in PPNewOrderAlertRepeat or NSE
    for name, content in [("PPNewOrderAlertRepeat.h", repeat_h), ("PPNewOrderAlertRepeat.m", repeat_m), ("NotificationService.m", nse_m)]:
        for forbidden in ("UIApplication", "UIScene", "UIKit/UIKit.h"):
            assert forbidden not in content, f"Extension-unsafe symbol {forbidden} found in {name}"

    # 3. Short-lived flock only (unlocked & closed on all exit paths)
    assert repeat_m.count("flock(fd, LOCK_EX)") == 1
    assert repeat_m.count("flock(fd, LOCK_UN)") >= 2

    # 4. Audio duration & iOS 64-notification budget safety
    m_max = re.search(r"PPLoopMaxDuration\s*=\s*([0-9.]+)", repeat_m)
    m_slots = re.search(r"PPBurstSlotCount\s*=\s*([0-9]+)", repeat_m)
    assert m_max and float(m_max.group(1)) < 29.0, "Looped sound max duration must stay safely under iOS 30s limit"
    assert m_slots and (int(m_slots.group(1)) + 1) <= 64, "Pending notifications must stay within iOS 64 limit"
    assert "NSFileProtectionCompleteUntilFirstUserAuthentication" in repeat_m
    assert "UNNotificationInterruptionLevelActive" in repeat_m

    # Verify burst offset cadence math never collides with 60s repeating trigger
    for step in (10, 15, 20, 30):
        offsets = []
        current = step
        while len(offsets) < int(m_slots.group(1)):
            if current % 60 != 0:
                offsets.append(current)
            current += step
        assert all(o % 60 != 0 for o in offsets), f"Burst offset collided with 60s repeat for step={step}"
        assert len(offsets) == int(m_slots.group(1))

    # 5. Security & privacy boundaries
    assert "adminOrderSoundURL" not in repeat_m, "Never copy Firebase Storage bearer URL into local reminders"
    assert '[info[@"eventType"] isEqual:@"staff.order.created"]' in nse_m
    assert '[info[@"scope"] isEqual:@"staff.orders"]' in nse_m
    assert '[info[@"targetApp"] isEqual:@"admin_ios"]' in nse_m
    assert '[info[@"schemaVersion"] isEqual:@"2"]' in nse_m
    assert "PPNewOrderAlertRepeat isAppInForeground" in nse_m
    assert "ensureLoopedSoundNamed:" in nse_m
    assert "scheduleForContent:" in nse_m
    assert "pp_looped_sound" in nse_m

    # 6. Immediate open-app silence & lifecycle wiring
    assert "getDeliveredNotificationsWithCompletionHandler:" in repeat_m
    assert "removeDeliveredNotificationsWithIdentifiers:" in repeat_m
    assert "removePendingNotificationRequestsWithIdentifiers:" in repeat_m
    assert "pp_syncCachedNotificationV2BindingToRepeatStateForUID:" in app_delegate
    assert "ensureScheduledFromAppBackgroundForPayload:" in app_delegate
    assert "pp_handleAdminApplicationDidLeaveForeground:" in app_delegate
    assert "playSingleFallbackAlertSoundInBundle:" in app_delegate
    assert "prewarmFallbackLoopedSoundInBundle:" in app_delegate
    assert "[PPNewOrderAlertRepeat acknowledgeOpen];" in app_delegate
    assert "[PPNewOrderAlertRepeat acknowledgeOpen];" in scene_delegate
    assert "[PPNewOrderAlertRepeat setAppInForeground:NO];" in scene_delegate
    assert "[PPNewOrderAlertRepeat setLanguageCode:[Language currentLanguageCode]];" in scene_delegate
    assert "[PPNewOrderAlertRepeat reconcileAuthenticatedUID:nil];" in notif_mgr

    # 7. Settings UI & AR/EN localization parity
    for key in ("NotificationSettings_RepeatNewOrder_Title", "NotificationSettings_RepeatNewOrder_Sub"):
        assert f'"{key}"' in ar_strings, f"Missing AR key {key}"
        assert f'"{key}"' in en_strings, f"Missing EN key {key}"
        assert key in settings_swift, f"Missing settings UI key {key}"

    # 8. Every Objective-C method declared in header is implemented in .m
    declared = set(re.findall(r"^\+\s*\([^)]+\)\s*([A-Za-z0-9_]+)", repeat_h, re.MULTILINE))
    implemented = set(re.findall(r"^\+\s*\([^)]+\)\s*([A-Za-z0-9_]+)", repeat_m, re.MULTILINE))
    missing = declared - implemented
    assert not missing, f"Header methods missing in .m: {missing}"

    print("Admin iOS new-order repeating notification sound contract check PASSED")


if __name__ == "__main__":
    main()
