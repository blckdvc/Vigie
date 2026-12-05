#include "CSMART.h"

#include <string.h>
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOCFPlugIn.h>
#include <IOKit/storage/ata/ATASMARTLib.h>
#include <IOKit/storage/nvme/NVMeSMARTLibExternal.h>

// The SMART user clients are reached through IOKit CFPlugIns (COM-style
// interfaces), which is why this small part is written in C.

static IOReturn open_plugin(io_service_t service, CFUUIDRef type, CFUUIDRef iid,
                            IOCFPlugInInterface ***plugin, void **iface) {
    SInt32 score = 0;
    *plugin = NULL;
    *iface = NULL;
    IOReturn kr = IOCreatePlugInInterfaceForService(service, type, kIOCFPlugInInterfaceID, plugin, &score);
    if (kr != kIOReturnSuccess || *plugin == NULL) return kr != kIOReturnSuccess ? kr : kIOReturnError;
    HRESULT hr = (**plugin)->QueryInterface(*plugin, CFUUIDGetUUIDBytes(iid), (LPVOID *)iface);
    if (hr != S_OK || *iface == NULL) {
        IODestroyPlugInInterface(*plugin);
        *plugin = NULL;
        return kIOReturnError;
    }
    return kIOReturnSuccess;
}

int vg_nvme_read(io_service_t service, uint8_t *smartLog, uint8_t *identify, int *haveIdentify) {
    IOCFPlugInInterface **plugin;
    void *raw;
    *haveIdentify = 0;
    IOReturn kr = open_plugin(service, kIONVMeSMARTUserClientTypeID, kIONVMeSMARTInterfaceID, &plugin, &raw);
    if (kr != kIOReturnSuccess) return kr;
    IONVMeSMARTInterface **smart = (IONVMeSMARTInterface **)raw;

    NVMeSMARTData data;
    memset(&data, 0, sizeof(data));
    kr = (*smart)->SMARTReadData(smart, &data);
    if (kr == kIOReturnSuccess) memcpy(smartLog, &data, 512);

    if (kr == kIOReturnSuccess && identify != NULL) {
        memset(identify, 0, 4096);
        if ((*smart)->GetIdentifyData(smart, identify, 0) == kIOReturnSuccess) *haveIdentify = 1;
    }

    (*smart)->Release(smart);
    IODestroyPlugInInterface(plugin);
    return kr;
}

int vg_ata_read(io_service_t service, uint8_t *data, uint8_t *thresholds, uint8_t *identify,
                int *exceeded, int *haveThresholds, int *haveIdentify, int *haveStatus) {
    IOCFPlugInInterface **plugin;
    void *raw;
    *exceeded = 0; *haveThresholds = 0; *haveIdentify = 0; *haveStatus = 0;
    IOReturn kr = open_plugin(service, kIOATASMARTUserClientTypeID, kIOATASMARTInterfaceID, &plugin, &raw);
    if (kr != kIOReturnSuccess) return kr;
    IOATASMARTInterface **smart = (IOATASMARTInterface **)raw;

    (*smart)->SMARTEnableDisableOperations(smart, true);

    ATASMARTData d;
    memset(&d, 0, sizeof(d));
    kr = (*smart)->SMARTReadData(smart, &d);
    if (kr == kIOReturnSuccess) {
        memcpy(data, &d, 512);

        ATASMARTDataThresholds t;
        memset(&t, 0, sizeof(t));
        if ((*smart)->SMARTReadDataThresholds(smart, &t) == kIOReturnSuccess) {
            memcpy(thresholds, &t, 512);
            *haveThresholds = 1;
        }

        Boolean bad = false;
        if ((*smart)->SMARTReturnStatus(smart, &bad) == kIOReturnSuccess) {
            *exceeded = bad ? 1 : 0;
            *haveStatus = 1;
        }

        UInt32 got = 0;
        memset(identify, 0, 512);
        if ((*smart)->GetATAIdentifyData(smart, identify, 512, &got) == kIOReturnSuccess && got >= 512) {
            *haveIdentify = 1;
        }
    }

    (*smart)->Release(smart);
    IODestroyPlugInInterface(plugin);
    return kr;
}
