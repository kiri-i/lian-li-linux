use super::{is_non_unique_serial, DetectedDevice, DetectedHidDevice};
use anyhow::Result;
use hidapi::HidApi;
use lianli_shared::device_id::{uses_hid, DeviceFamily, UsbId, KNOWN_DEVICES};
use rusb::{Device, GlobalContext};
use std::collections::HashSet;
use tracing::debug;

/// Derive the USB port path of the device that owns a given hidraw node.
///
/// Walks `/sys/class/hidraw/<name>` up the device tree until it finds the
/// USB device directory (named like `<bus>-<port>[.<port>...]`). This is
/// the per-device equivalent of the old `usb_port_path(vid, pid)` helper,
/// which returned the first matching device for a VID/PID and therefore
/// collapsed daisy-chained devices (e.g. TL LCDs all reporting iSerial
/// `TL_LCDV0.1`) onto the same identifier.
pub(super) fn port_path_from_hidraw_path(hidraw_path: &std::ffi::CStr) -> Option<String> {
    let path_str = hidraw_path.to_str().ok()?;
    let hidraw_name = std::path::Path::new(path_str).file_name()?.to_str()?;
    let sys_path = std::path::Path::new("/sys/class/hidraw").join(hidraw_name);
    let canon = std::fs::canonicalize(&sys_path).ok()?;
    // canon resembles:
    //   /sys/devices/.../usb3/3-10/3-10.3/3-10.3.1/3-10.3.1:1.0/0003:VID:PID.NNNN/hidraw/hidrawN
    // The USB device directory has the form `<bus>-<port>[.<port>...]` —
    // it contains '-' but no ':' (interface dirs are `:I.A`, HID dirs are
    // `0003:VID:PID.NNNN`).
    for ancestor in canon.ancestors() {
        if let Some(name) = ancestor.file_name().and_then(|n| n.to_str()) {
            if name.contains('-') && !name.contains(':') {
                return Some(name.to_string());
            }
        }
    }
    None
}

/// Enumerate all Lian Li USB devices on the system.
pub fn enumerate_devices() -> Result<Vec<DetectedDevice>> {
    let usb_devices = rusb::devices()?;
    let mut found = Vec::new();

    for device in usb_devices.iter() {
        let desc = match device.device_descriptor() {
            Ok(d) => d,
            Err(_) => continue,
        };

        let vid = desc.vendor_id();
        let pid = desc.product_id();
        let id = UsbId::new(vid, pid);

        if let Some(entry) = KNOWN_DEVICES.iter().find(|e| e.id == id) {
            let bus = device.bus_number();
            let address = device.address();

            let serial = device
                .open()
                .ok()
                .and_then(|h| h.read_serial_number_string_ascii(&desc).ok());

            debug!(
                "Found {} ({:04x}:{:04x}) at bus {} addr {} serial={}",
                entry.name,
                vid,
                pid,
                bus,
                address,
                serial.as_deref().unwrap_or("none")
            );

            found.push(DetectedDevice {
                device,
                family: entry.family,
                name: entry.name,
                vid,
                pid,
                bus,
                address,
                serial,
                hid_usage_page: entry.hid_usage_page,
            });
        }
    }

    found.sort_by_key(|d| (d.bus, d.address));
    Ok(found)
}

/// Enumerate all known Lian Li HID devices.
///
/// When a device entry specifies `hid_usage_page`, only the HID interface
/// matching that usage page is returned. Otherwise, deduplicates by
/// vid:pid:serial to avoid opening the wrong interface.
pub fn enumerate_hid_devices(api: &HidApi) -> Vec<DetectedHidDevice> {
    let mut found = Vec::new();
    let mut seen = HashSet::new();

    for dev_info in api.device_list() {
        let vid = dev_info.vendor_id();
        let pid = dev_info.product_id();
        let id = UsbId::new(vid, pid);

        if let Some(entry) = KNOWN_DEVICES.iter().find(|e| e.id == id) {
            if !uses_hid(entry.family) {
                continue;
            }

            if let Some(required_page) = entry.hid_usage_page {
                if dev_info.usage_page() != required_page {
                    continue;
                }
            } else {
                // No usage page filter — deduplicate to avoid opening
                // multiple HID interfaces of the same physical device.
                // When the serial is non-unique (empty, or known shared
                // across daisy-chained devices like TL LCDs whose iSerial
                // is always `TL_LCDV0.1`), fall back to the hidraw path
                // so each chained device is enumerated separately.
                let serial_str = dev_info.serial_number().unwrap_or("").to_string();
                let dedup_key = if serial_str.is_empty() || is_non_unique_serial(&serial_str) {
                    (
                        vid,
                        pid,
                        format!("path:{}", dev_info.path().to_string_lossy()),
                    )
                } else {
                    (vid, pid, serial_str)
                };
                if !seen.insert(dedup_key) {
                    continue;
                }
            }

            let serial = dev_info.serial_number().map(|s| s.to_string());

            debug!(
                "Found HID {} ({:04x}:{:04x}) usage_page={:#06x} path={:?} serial={:?}",
                entry.name,
                vid,
                pid,
                dev_info.usage_page(),
                dev_info.path(),
                serial
            );

            let hid_path = dev_info.path().to_owned();
            let usb_port_path = port_path_from_hidraw_path(&hid_path);
            found.push(DetectedHidDevice {
                family: entry.family,
                name: entry.name,
                vid,
                pid,
                path: hid_path,
                usb_port_path,
                serial,
            });
        }
    }

    found
}

/// Find HID devices matching a specific family.
pub(super) fn find_hid_devices_by_family(
    api: &HidApi,
    family: DeviceFamily,
) -> Vec<DetectedHidDevice> {
    enumerate_hid_devices(api)
        .into_iter()
        .filter(|d| d.family == family)
        .collect()
}

/// Find the rusb `Device` matching a VID/PID pair.
pub(super) fn find_usb_device(vid: u16, pid: u16) -> Option<Device<GlobalContext>> {
    rusb::devices().ok()?.iter().find(|d| {
        d.device_descriptor()
            .map(|desc| desc.vendor_id() == vid && desc.product_id() == pid)
            .unwrap_or(false)
    })
}
