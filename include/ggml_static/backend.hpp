#pragma once

/**
 * @file
 * For the model libraries. Everything that creates a ggml backend goes through
 * here: ggml's Vulkan device setup is not thread-safe, and a device that failed
 * once must not be used again in the process, whichever library asks. Do not
 * use ggml's global registry (`ggml_backend_dev_count`, `ggml_backend_dev_get`):
 * without a Vulkan loader it crashes the process on Windows and Linux.
 */

#include "ggml_static/device.hpp"
#include "ggml_static/error.hpp"

#include <ggml-backend.h>

#include <cstddef>
#include <functional>
#include <optional>
#include <string>
#include <vector>

namespace ggs
{

struct InitialisedBackend {
    ggml_backend_t backend = nullptr;
    Device device;
};

/** Throws `Error::UnsupportedCpu` when no CPU backend can run on this CPU. */
void requireCpuBackend();

/**
 * @return The first node of `inGraph` that `inDevice` cannot run, or null.
 *         Call only from a `SupportCheck`: on Vulkan the query creates the
 *         device, and the caller of the check handles that failing.
 */
ggml_tensor* firstUnsupportedNode(ggml_backend_dev_t inDevice, ggml_cgraph* inGraph);

/**
 * Given a device, returns the first op of the model it cannot run, or an empty
 * string. An empty function counts every device as able to run the model.
 */
using SupportCheck = std::function<std::string(ggml_backend_dev_t inDevice)>;

/**
 * Checks the devices `initBackend(inDevice, ...)` would check: the one named,
 * or for Auto the GPUs in Auto order up to the first one that is supported or
 * could not be created, and the CPU when every GPU is unsupported.
 *
 * @param inDevice An index into `availableDevices()`, or empty for Auto.
 * @return One entry per device of `availableDevices()`, empty for a device
 *         not checked.
 */
std::vector<std::optional<DeviceSupport>> checkDeviceSupport(std::optional<std::size_t> inDevice,
                                                             const SupportCheck& inCheck);

/**
 * Initialises the backend for one of `availableDevices()`, checking only the
 * devices it tries. Naming a device that cannot run the model or fails to
 * initialise throws `Error::DeviceUnavailable`. Auto passes over the GPUs that
 * lack an op, tries one GPU, and falls back to the CPU if it does not start.
 * For the CPU, a failure to initialise throws `Error::OutOfMemory`, and a CPU
 * no variant supports `Error::UnsupportedCpu`.
 *
 * @param inDevice An index into `availableDevices()`, or empty for Auto.
 * @return A backend the caller owns, and the device it runs on.
 */
InitialisedBackend initBackend(std::optional<std::size_t> inDevice, const SupportCheck& inCheck);

/**
 * @return Another backend on the device of `inBackend`, which the caller owns:
 *         a backend runs one graph at a time.
 */
ggml_backend_t initSecondBackend(ggml_backend_t inBackend);

/** @return A CPU backend the caller owns. Throws as `initBackend` does for the CPU. */
ggml_backend_t initCpuBackend();

} // namespace ggs
