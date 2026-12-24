#pragma once

#include <functional>
#include <string_view>

namespace ggs
{

/** Ordered most severe first, so a threshold compares as `<=`. */
enum class LogLevel {
    Off,
    Error,
    Warn,
    Info,
    Debug,
};

/**
 * @param inLevel Severity of this message.
 * @param inText One log line, newline included. Valid only for the duration of
 *        the call.
 */
using LogCallback = std::function<void(LogLevel inLevel, std::string_view inText)>;

/**
 * Install the sink for ggml's log messages, this library's own (why a device
 * was passed over, prefixed `ggml-static: `) and those of the model libraries
 * built on it, each with its own prefix. The default is silence.
 *
 * Process-global, like ggml's log hook: the last call wins. Not synchronised;
 * call it before loading a model. The callback must be safe to call from
 * several threads at once: ggml may log from its worker threads. ggml's Vulkan
 * backend writes some errors and warnings straight to `std::cerr`, bypassing it.
 *
 * @param inCallback Where messages go. Empty restores silence.
 * @param inMaxLevel How far down to report. Anything less severe than this is
 *        dropped before the callback sees it, so `Warn` passes warnings and
 *        errors, and `Debug` passes everything.
 */
void setLogCallback(LogCallback inCallback, LogLevel inMaxLevel = LogLevel::Warn);

/**
 * For model libraries: point ggml's global log hook at the sink, replacing
 * ggml's own handler, which writes every message to stderr. The functions of
 * device.hpp and backend.hpp do it themselves; call it before any earlier use
 * of ggml. Idempotent and thread-safe.
 */
void installLogHook();

/** @return Whether a message of `inLevel` reaches a sink. */
bool logEnabled(LogLevel inLevel);

/** For model libraries: sends `inSource: inText` and a newline to the sink. */
void logMessage(LogLevel inLevel, std::string_view inSource, std::string_view inText);

} // namespace ggs
