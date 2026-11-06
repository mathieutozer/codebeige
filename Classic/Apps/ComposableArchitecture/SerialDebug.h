/*
 * SerialDebug.h - Debug output via serial port for Classic Mac OS
 *
 * This library provides debug logging that outputs via the serial port
 * (Modem port / Port A) to the host system when running under BasiliskII.
 *
 * Setup (BasiliskII prefs):
 *   seriala |tee /tmp/classic_debug.log
 *
 * Then on the host, you can:
 *   tail -f /tmp/classic_debug.log
 *
 * Usage:
 *   #include "SerialDebug.h"
 *
 *   // Initialize once at startup
 *   SerialDebug::init();
 *
 *   // Log messages
 *   DEBUG_LOG("Hello from Classic Mac!");
 *   DEBUG_LOG("Counter value: %d", count);
 *   DEBUG_LOG_HEX("Pointer", ptr);
 *
 *   // Cleanup on quit (optional)
 *   SerialDebug::shutdown();
 */

#pragma once

#if defined(SERIALDEBUG_DISABLE) || defined(RELEASE_BUILD)

// Include standard headers even when disabled, in case other code depends on them
#include <cstdio>
#include <cstring>
#include <cstdarg>

// Stubbed-out versions to avoid any I/O when chasing crashes
namespace SerialDebug {
inline short init(const char* = nullptr) { return 0; }  // Returns 0 (noErr) without needing Mac headers
inline void shutdown() {}
inline void write(const char*) {}
inline void write(const char*, size_t) {}
inline void log(const char*, ...) {}
inline void logHex(const char*, unsigned long) {}
inline void logPtr(const char*, const void*) {}
inline void logEnter(const char*) {}
inline void logExit(const char*) {}
inline void logTimed(const char*, ...) {}
namespace detail {
inline void logTagged(const char*) {}
inline void logInt(const char*, int) {}
inline void logInt2(const char*, int, int) {}
inline void logStr(const char*, const char*) {}
} // namespace detail
} // namespace SerialDebug

#define DEBUG_LOG(...)
#define DEBUG_LOG_HEX(label, value)
#define DEBUG_LOG_PTR(label, ptr)
#define DEBUG_ENTER()
#define DEBUG_EXIT()
#define DEBUG_LOG_TIMED(...)
#define DEBUG_ONLY_LOG(...)
#define DEBUG_ASSERT(cond) ((void)0)
#define DEBUG_STATE(name, value)
#define DEBUG_ACTION(name)

#else

#include <Devices.h>
#include <Serial.h>
#include <cstdio>
#include <cstring>
#include <cstdarg>

namespace SerialDebug {

namespace detail {
    // Serial port reference numbers
    inline short gOutRefNum = 0;
    inline short gInRefNum = 0;
    inline bool gSerialInitialized = false;
    inline bool gFileInitialized = false;

    // App name for log identification (set by init)
    inline char gAppName[64] = "Unknown";

    // Buffer for formatted output
    constexpr size_t kBufferSize = 512;
    inline char gBuffer[kBufferSize];

    // Open the debug log file, trying multiple paths:
    //   1. "Unix:serial_debug.log" - BasiliskII host filesystem
    //   2. ":serial_debug.log"     - relative to app folder (Classic Environment on Tiger)
    inline FILE* openLogFile() {
        FILE* f = std::fopen("Unix:serial_debug.log", "a");
        if (!f) f = std::fopen(":serial_debug.log", "a");
        return f;
    }

    // File-based fallback logging
    inline void logToFile(const char* msg) {
        FILE* f = openLogFile();
        if (f) {
            std::fputs(msg, f);
            std::fflush(f);
            std::fclose(f);
        }
    }

    // Log with app name prefix (no vsnprintf, safe for 68k)
    inline void logTagged(const char* msg) {
        FILE* f = openLogFile();
        if (f) {
            // Write tick count for relative timing
            char tickBuf[16];
            unsigned long ticks = TickCount();
            std::snprintf(tickBuf, sizeof(tickBuf), "%lu", ticks);
            std::fputs("[", f);
            std::fputs(gAppName, f);
            std::fputs(" t=", f);
            std::fputs(tickBuf, f);
            std::fputs("] ", f);
            std::fputs(msg, f);
            std::fputs("\n", f);
            std::fflush(f);
            std::fclose(f);
        }
    }

    // Log with a label and integer value (safe for 68k - uses snprintf, not vsnprintf)
    inline void logInt(const char* label, int value) {
        char buf[256];
        std::snprintf(buf, sizeof(buf), "%s: %d", label, value);
        logTagged(buf);
    }

    // Log with a label and two integer values
    inline void logInt2(const char* label, int a, int b) {
        char buf[256];
        std::snprintf(buf, sizeof(buf), "%s: %d, %d", label, a, b);
        logTagged(buf);
    }

    // Log with a label and string value (safe for 68k)
    inline void logStr(const char* label, const char* value) {
        char buf[256];
        // Truncate value to fit buffer
        std::snprintf(buf, sizeof(buf), "%s: %.200s", label, value ? value : "(null)");
        logTagged(buf);
    }

    inline void logToBoot(const char* msg) {
        FILE* f = std::fopen("Unix:boot.log", "a");
        if (!f) f = std::fopen(":boot.log", "a");
        if (f) {
            std::fputs(msg, f);
            std::fputc('\n', f);
            std::fclose(f);
        }
    }
}

// Initialize the serial port for debug output
// Call this once at application startup
// Falls back to file logging if serial fails
// appName is included in all subsequent log lines for identification
inline OSErr init(const char* appName = "App") {
    // Set app name for tagged logging
    std::strncpy(detail::gAppName, appName, sizeof(detail::gAppName) - 1);
    detail::gAppName[sizeof(detail::gAppName) - 1] = '\0';

    if (detail::gSerialInitialized || detail::gFileInitialized) {
        return noErr;
    }

    // Always enable file logging as fallback
    detail::gFileInitialized = true;
    detail::logTagged("=== SerialDebug::init() ===");

    // Many emulators/drivers can hang on serial init; keep it optional
    const bool enableSerial = false;
    if (!enableSerial) {
        return noErr;
    }

    OSErr err;

    // Open the modem port (Port A) for output
    // .AOut is the output driver for the modem port
    err = OpenDriver("\p.AOut", &detail::gOutRefNum);
    if (err != noErr) {
        char buf[64];
        std::snprintf(buf, sizeof(buf), "OpenDriver .AOut failed: %d\n", err);
        detail::logToFile(buf);
        return err;
    }
    detail::logToFile("OpenDriver .AOut succeeded\n");

    // Open input driver too (needed for proper serial operation)
    err = OpenDriver("\p.AIn", &detail::gInRefNum);
    if (err != noErr) {
        char buf[64];
        std::snprintf(buf, sizeof(buf), "OpenDriver .AIn failed: %d\n", err);
        detail::logToFile(buf);
        CloseDriver(detail::gOutRefNum);
        return err;
    }
    detail::logToFile("OpenDriver .AIn succeeded\n");

    // Configure serial port: 9600 baud, 8 data bits, no parity, 1 stop bit
    // This matches typical terminal settings
    err = SerReset(detail::gOutRefNum, short(baud9600 + data8 + noParity + stop10));
    if (err != noErr) {
        char buf[64];
        std::snprintf(buf, sizeof(buf), "SerReset failed: %d\n", err);
        detail::logToFile(buf);
        CloseDriver(detail::gInRefNum);
        CloseDriver(detail::gOutRefNum);
        return err;
    }
    detail::logToFile("SerReset succeeded\n");

    detail::gSerialInitialized = true;

    // Send initialization message
    const char* initMsg = "\n=== Classic Mac Debug Output Started ===\n";
    long count = strlen(initMsg);
    FSWrite(detail::gOutRefNum, &count, initMsg);
    detail::logToFile("Serial init complete, sent init message\n");
    detail::logToBoot("serialdebug: init exit (serial enabled)");

    return noErr;
}

// Shutdown the serial port
// Call this before application exit
inline void shutdown() {
    if (detail::gSerialInitialized) {
        const char* shutdownMsg = "=== Classic Mac Debug Output Ended ===\n";
        long count = strlen(shutdownMsg);
        FSWrite(detail::gOutRefNum, &count, shutdownMsg);

        CloseDriver(detail::gInRefNum);
        CloseDriver(detail::gOutRefNum);
        detail::gSerialInitialized = false;
    }

    if (detail::gFileInitialized) {
        detail::logToFile("=== SerialDebug::shutdown() ===\n");
        detail::gFileInitialized = false;
    }
}

// Write a raw string to the serial port
inline void write(const char* str) {
    if (detail::gFileInitialized) {
        detail::logToFile(str);
    }
    if (detail::gSerialInitialized) {
        long count = strlen(str);
        FSWrite(detail::gOutRefNum, &count, str);
    }
}

// Write a raw string with length to the serial port
inline void write(const char* str, size_t len) {
    if (detail::gFileInitialized) {
        detail::logToFile(str);
    }
    if (detail::gSerialInitialized) {
        long count = static_cast<long>(len);
        FSWrite(detail::gOutRefNum, &count, str);
    }
}

// Write a formatted string (printf-style) to the serial port and file
inline void log(const char* fmt, ...) {
    va_list args;
    va_start(args, fmt);
    int len = vsnprintf(detail::gBuffer, detail::kBufferSize - 2, fmt, args);
    va_end(args);

    if (len > 0) {
        // Strip trailing newline — logTagged adds its own
        if (len > 0 && detail::gBuffer[len - 1] == '\n') {
            detail::gBuffer[len - 1] = '\0';
            len--;
        }

        // Always log to file (with app tag)
        if (detail::gFileInitialized) {
            detail::logTagged(detail::gBuffer);
        }

        // Also log to serial if initialized
        if (detail::gSerialInitialized) {
            long count = len;
            FSWrite(detail::gOutRefNum, &count, detail::gBuffer);
        }
    }
}

// Log a hex value with a label
inline void logHex(const char* label, unsigned long value) {
    log("%s: 0x%08lX", label, value);
}

// Log a pointer with a label
inline void logPtr(const char* label, const void* ptr) {
    log("%s: %p", label, ptr);
}

// Log entry to a function
inline void logEnter(const char* funcName) {
    log(">>> %s", funcName);
}

// Log exit from a function
inline void logExit(const char* funcName) {
    log("<<< %s", funcName);
}

// Log with timestamp (tick count since boot)
inline void logTimed(const char* fmt, ...) {
    // Get tick count (60ths of a second since boot)
    unsigned long ticks = TickCount();

    // Format: [TICKS] message
    int prefixLen = snprintf(detail::gBuffer, 32, "[%lu] ", ticks);

    va_list args;
    va_start(args, fmt);
    int msgLen = vsnprintf(detail::gBuffer + prefixLen,
                           detail::kBufferSize - prefixLen - 2,
                           fmt, args);
    va_end(args);

    if (msgLen > 0) {
        int totalLen = prefixLen + msgLen;

        // Add newline if not present
        if (detail::gBuffer[totalLen - 1] != '\n') {
            detail::gBuffer[totalLen] = '\n';
            detail::gBuffer[totalLen + 1] = '\0';
            totalLen++;
        }

        // Log to file
        if (detail::gFileInitialized) {
            detail::logToFile(detail::gBuffer);
        }

        // Log to serial
        if (detail::gSerialInitialized) {
            long count = totalLen;
            FSWrite(detail::gOutRefNum, &count, detail::gBuffer);
        }
    }
}

} // namespace SerialDebug

// ============================================================================
// Convenience macros
// ============================================================================

// Basic logging
#define DEBUG_LOG(...) SerialDebug::log(__VA_ARGS__)

// Hex value logging
#define DEBUG_LOG_HEX(label, value) SerialDebug::logHex(label, static_cast<unsigned long>(value))

// Pointer logging
#define DEBUG_LOG_PTR(label, ptr) SerialDebug::logPtr(label, ptr)

// Function entry/exit tracing
#define DEBUG_ENTER() SerialDebug::logEnter(__func__)
#define DEBUG_EXIT() SerialDebug::logExit(__func__)

// Timed logging (includes tick count)
#define DEBUG_LOG_TIMED(...) SerialDebug::logTimed(__VA_ARGS__)

// Conditional logging (only in debug builds)
#ifdef DEBUG
    #define DEBUG_ONLY_LOG(...) SerialDebug::log(__VA_ARGS__)
#else
    #define DEBUG_ONLY_LOG(...) ((void)0)
#endif

// Assert with logging
#define DEBUG_ASSERT(cond) do { \
    if (!(cond)) { \
        SerialDebug::log("ASSERTION FAILED: %s at %s:%d", #cond, __FILE__, __LINE__); \
    } \
} while(0)

// Log state changes (useful for TCA)
#define DEBUG_STATE(name, value) SerialDebug::log("STATE %s = %d", name, static_cast<int>(value))

// Log action dispatch (useful for TCA)
#define DEBUG_ACTION(name) SerialDebug::log("ACTION: %s", name)

#endif // SERIALDEBUG_DISABLE || RELEASE_BUILD
