/* SPDX-License-Identifier: MIT
 * Based on capslkagent src/led.rs, macOS Caps Lock backend.
 * Copyright (c) 2026 Diego; C adaptation for Sengen, 2026.
 * Source: https://github.com/jagenaujagenau/capslkagent/blob/8c7511f65c6e51e1ad6f1ec8f011fd43241e91ad/src/led.rs
 * See capslkagent-MIT.txt in the distributed third-party notices.
 */
#include "CapsLockToggler.h"
#include <IOKit/IOKitLib.h>
#include <IOKit/hidsystem/IOHIDLib.h>
#include <IOKit/hidsystem/IOHIDParameter.h>

static bool connect_hid(io_connect_t *connection) {
    CFMutableDictionaryRef match = IOServiceMatching(kIOHIDSystemClass);
    if (!match) return false;
    io_service_t service = IOServiceGetMatchingService(0, match);
    if (!service) return false;
    kern_return_t status = IOServiceOpen(service, mach_task_self(), kIOHIDParamConnectType, connection);
    IOObjectRelease(service);
    return status == KERN_SUCCESS;
}

int sengen_capslock_read(void) {
    io_connect_t connection = 0;
    if (!connect_hid(&connection)) return -1;
    bool state = false;
    kern_return_t status = IOHIDGetModifierLockState(connection, kIOHIDCapsLockState, &state);
    IOServiceClose(connection);
    return status == KERN_SUCCESS ? (state ? 1 : 0) : -1;
}

bool sengen_capslock_set(bool desired) {
    io_connect_t connection = 0;
    if (!connect_hid(&connection)) return false;
    bool current = false;
    kern_return_t status = IOHIDGetModifierLockState(connection, kIOHIDCapsLockState, &current);
    if (status == KERN_SUCCESS && current != desired) {
        status = IOHIDSetModifierLockState(connection, kIOHIDCapsLockState, desired);
    }
    IOServiceClose(connection);
    return status == KERN_SUCCESS;
}
