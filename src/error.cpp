#include "ggml_static/error.hpp"

namespace ggs
{

Exception::Exception(Error inError, const std::string& inMessage)
    : std::runtime_error(inMessage)
    , mError(inError)
{
}

} // namespace ggs
