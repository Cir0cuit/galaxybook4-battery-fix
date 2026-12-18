// SPDX-License-Identifier: GPL-2.0
/*
 * Samsung Galaxy Book: enumerate the battery and AC adapter after a boot on
 * battery power.
 *
 * When the laptop starts on battery power (and the second byte of the EC
 * field B1RR is 30 or more), the firmware sets a flag in the EC _REG method
 * that makes _STA of the battery (PNP0C0A) and the AC adapter (ACPI0003)
 * return 0 during the first namespace scan. Later it clears the flag, sends a
 * Device Check notification to both and reports them present. Linux ignores
 * Device Check on devices without a hotplug handler, so neither device is
 * ever enumerated and the system runs without a battery or AC power supply.
 *
 * This module listens for that notification and rescans the two devices once
 * they report present. It also checks once at load and a few times afterwards,
 * for the case that the notification was sent before the module was loaded.
 */

#define pr_fmt(fmt) KBUILD_MODNAME ": " fmt

#include <linux/acpi.h>
#include <linux/dmi.h>
#include <linux/module.h>
#include <linux/workqueue.h>

#define MAX_DEVS	4
#define POLL_INTERVAL	(2 * HZ)
#define POLL_COUNT	60

static acpi_handle handles[MAX_DEVS];
static bool notify_installed[MAX_DEVS];
static unsigned int num_handles;
static unsigned int polls_left = POLL_COUNT;

static void rescan_fn(struct work_struct *work);
static DECLARE_DELAYED_WORK(rescan_work, rescan_fn);

static void rescan_fn(struct work_struct *work)
{
	unsigned int i, missing = 0;

	for (i = 0; i < num_handles; i++) {
		struct acpi_device *adev = acpi_get_acpi_dev(handles[i]);

		if (!adev)
			continue;

		if (!acpi_device_enumerated(adev)) {
			acpi_bus_get_status(adev);
			if (adev->status.present) {
				int ret;

				acpi_scan_lock_acquire();
				ret = acpi_bus_scan(handles[i]);
				acpi_scan_lock_release();
				if (ret)
					pr_warn("rescan of %s failed: %d\n",
						dev_name(&adev->dev), ret);
				else
					pr_info("enumerated %s\n",
						dev_name(&adev->dev));
			}
			if (!acpi_device_enumerated(adev))
				missing++;
		}
		acpi_put_acpi_dev(adev);
	}

	if (missing && polls_left) {
		polls_left--;
		schedule_delayed_work(&rescan_work, POLL_INTERVAL);
	}
}

static void notify_handler(acpi_handle handle, u32 event, void *context)
{
	if (event == ACPI_NOTIFY_BUS_CHECK || event == ACPI_NOTIFY_DEVICE_CHECK)
		mod_delayed_work(system_wq, &rescan_work, 0);
}

static acpi_status add_handle(acpi_handle handle, u32 level, void *context,
			      void **ret)
{
	if (num_handles < MAX_DEVS)
		handles[num_handles++] = handle;
	return AE_OK;
}

static const struct dmi_system_id galaxybook_ids[] = {
	{
		.matches = {
			DMI_MATCH(DMI_SYS_VENDOR, "SAMSUNG ELECTRONICS CO., LTD."),
			DMI_MATCH(DMI_PRODUCT_FAMILY, "Galaxy Book"),
		},
	},
	{ }
};
MODULE_DEVICE_TABLE(dmi, galaxybook_ids);

static int __init galaxybook_battery_rescan_init(void)
{
	unsigned int i;

	if (!dmi_check_system(galaxybook_ids))
		return -ENODEV;

	acpi_get_devices("PNP0C0A", add_handle, NULL, NULL);
	acpi_get_devices("ACPI0003", add_handle, NULL, NULL);
	if (!num_handles)
		return -ENODEV;

	for (i = 0; i < num_handles; i++)
		notify_installed[i] = ACPI_SUCCESS(
			acpi_install_notify_handler(handles[i],
						    ACPI_SYSTEM_NOTIFY,
						    notify_handler, NULL));

	schedule_delayed_work(&rescan_work, 0);
	return 0;
}

static void __exit galaxybook_battery_rescan_exit(void)
{
	unsigned int i;

	for (i = 0; i < num_handles; i++)
		if (notify_installed[i])
			acpi_remove_notify_handler(handles[i],
						   ACPI_SYSTEM_NOTIFY,
						   notify_handler);
	cancel_delayed_work_sync(&rescan_work);
}

module_init(galaxybook_battery_rescan_init);
module_exit(galaxybook_battery_rescan_exit);

MODULE_DESCRIPTION("Samsung Galaxy Book: enumerate battery and AC adapter after a boot on battery");
MODULE_AUTHOR("galaxybook4-battery-fix contributors");
MODULE_LICENSE("GPL");
