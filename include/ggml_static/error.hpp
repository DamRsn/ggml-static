#pragma once

#include <stdexcept>
#include <string>

namespace ggs
{

/** Why no backend could be created. */
enum class Error {
    // The device named does not exist, cannot run the model or failed to
    // initialise; or, under Auto, not even the CPU can run the model.
    DeviceUnavailable,
    OutOfMemory,
    // The CPU lacks the instruction set of every CPU-backend variant this build
    // has, or of the one `GGS_CPU_VARIANT` names (`cpuVariant`).
    UnsupportedCpu,
};

/** What the functions of `backend.hpp` throw. */
class Exception : public std::runtime_error
{
public:
    Exception(Error inError, const std::string& inMessage);

    Error error() const { return mError; }

private:
    Error mError;
};

} // namespace ggs
