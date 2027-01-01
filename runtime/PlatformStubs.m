/*
 * runtime/PlatformStubs.m
 *
 * Explicit absence responses for optional macOS-only subsystems (OpenCL, Steam).
 */
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

int32_t clGetPlatformIDs(uint32_t capacity, void **platforms, uint32_t *count) {
    (void)capacity;
    (void)platforms;
    if (count) *count = 0;
    return -1001; /* CL_PLATFORM_NOT_FOUND_KHR */
}

int32_t clGetDeviceIDs(void *platform, uint64_t deviceType, uint32_t numEntries, void **devices, uint32_t *numDevices) {
    (void)platform; (void)deviceType; (void)numEntries; (void)devices;
    if (numDevices) *numDevices = 0;
    return -1001;
}

int32_t clGetDeviceInfo(void *device, uint32_t param, size_t size, void *value, size_t *sizeRet) {
    (void)device; (void)param; (void)size; (void)value;
    if (sizeRet) *sizeRet = 0;
    return -33; /* CL_INVALID_DEVICE */
}

bool SteamAPI_RestartAppIfNecessary(uint32_t appID) {
    (void)appID;
    return false;
}

bool SteamAPI_Init(void) {
    return false;
}

int SteamInternal_SteamAPI_Init(const char *interfaceVersions, char (*outError)[1024]) {
    (void)interfaceVersions;
    const char msg[] = "Steam client is unavailable on iOS";
    if (outError) memcpy(*outError, msg, sizeof(msg));
    return 2; /* k_ESteamAPIInitResult_NoSteamClient */
}
