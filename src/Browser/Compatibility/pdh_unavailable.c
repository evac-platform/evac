/* SPDX-License-Identifier: GPL-3.0-or-later
 * Locally authored, diagnostic-only unavailable-capability adapter.
 * Implements no performance counters and never returns successful readings.
 * Independent source; no Microsoft implementation or SDK code is included.
 */
typedef unsigned int u32;
typedef unsigned long long uptr;
typedef void *handle;
typedef unsigned short wchar16;
typedef struct { u32 status; union { long long integer; double number; } value; } formatted_value;
_Static_assert(sizeof(void*) == 8 && sizeof(u32) == 4, "AMD64 only");
_Static_assert(sizeof(formatted_value) == 16, "PDH formatted value layout");
#define API __declspec(dllexport) u32 __stdcall
#define UNSUPPORTED 50u
#define INVALID_PARAMETER 87u

int __stdcall DllMain(void *module, u32 reason, void *reserved) {
    (void)module; (void)reason; (void)reserved; return 1;
}
API PdhOpenQueryW(const wchar16 *source, uptr user_data, handle *query) {
    (void)source; (void)user_data;
    if (!query) return INVALID_PARAMETER;
    *query = (handle)0; return UNSUPPORTED;
}
API PdhAddEnglishCounterW(handle query, const wchar16 *path, uptr user_data, handle *counter) {
    (void)query; (void)path; (void)user_data;
    if (!counter) return INVALID_PARAMETER;
    *counter = (handle)0; return UNSUPPORTED;
}
API PdhCloseQuery(handle query) { (void)query; return UNSUPPORTED; }
API PdhCollectQueryData(handle query) { (void)query; return UNSUPPORTED; }
API PdhRemoveCounter(handle counter) { (void)counter; return UNSUPPORTED; }
API PdhGetFormattedCounterValue(handle counter, u32 format, u32 *type, formatted_value *value) {
    (void)counter; (void)format;
    if (type) *type = 0;
    if (!value) return INVALID_PARAMETER;
    value->status = UNSUPPORTED; value->value.integer = 0; return UNSUPPORTED;
}
