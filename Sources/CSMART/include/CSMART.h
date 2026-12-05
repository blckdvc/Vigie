#ifndef CSMART_H
#define CSMART_H

#include <stdint.h>
#include <IOKit/IOKitLib.h>

/// Reads the NVMe SMART / Health log (512 bytes) and the Identify Controller
/// page (4096 bytes) of an "NVMe SMART Capable" service. Returns an IOReturn.
int vg_nvme_read(io_service_t service, uint8_t *smartLog, uint8_t *identify, int *haveIdentify);

/// Reads the ATA SMART attribute page, the threshold page and the IDENTIFY
/// DEVICE page (512 bytes each) of a "SMART Capable" service, plus the drive's
/// own verdict (exceeded = 1 when a threshold has been crossed).
/// Returns the IOReturn of the attribute read; the have* flags tell which of
/// the optional parts were obtained.
int vg_ata_read(io_service_t service, uint8_t *data, uint8_t *thresholds, uint8_t *identify,
                int *exceeded, int *haveThresholds, int *haveIdentify, int *haveStatus);

#endif
