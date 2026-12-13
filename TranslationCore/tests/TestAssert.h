#pragma once

#include <cstdlib>
#include <iostream>

#define TC_ASSERT(cond)                                                               \
    do {                                                                              \
        if (!(cond)) {                                                                \
            std::cerr << "[FAIL] " << __FILE__ << ":" << __LINE__ << " -> " << #cond  \
                      << std::endl;                                                   \
            std::exit(1);                                                             \
        }                                                                             \
    } while (0)
