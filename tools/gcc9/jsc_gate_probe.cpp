#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <memory>
#include <optional>
#include <string>
#include <vector>

namespace {

std::optional<std::size_t> qnx_safe_find_first_of(const std::string& input,
                                                  const char* chars)
{
    for (std::size_t i = 0; i < input.size(); ++i) {
        for (const char* c = chars; *c; ++c) {
            if (input[i] == *c) {
                return i;
            }
        }
    }
    return std::nullopt;
}

std::uint32_t checksum(const std::vector<std::string>& values)
{
    std::uint32_t hash = 2166136261u;
    for (const auto& value : values) {
        for (unsigned char ch : value) {
            hash ^= ch;
            hash *= 16777619u;
        }
    }
    return hash;
}

} // namespace

int main()
{
    auto values = std::make_unique<std::vector<std::string>>();
    values->push_back("JavaScriptCore");
    values->push_back("LLInt");
    values->push_back("QNX");
    values->push_back("ARM32");

    std::sort(values->begin(), values->end());

    const std::string probe = "Content-Type: text/html";
    const auto split = qnx_safe_find_first_of(probe, ":;");
    if (!split || *split != 12) {
        std::fprintf(stderr, "safe string search failed\n");
        return 2;
    }

    std::printf("BB10Browser JSC gate probe checksum=%u\n", checksum(*values));
    return 0;
}
