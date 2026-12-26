#pragma once

#include "managed_command.h"

namespace legion_control {
// Checks the command syntax advertised by --help, without hardware operations.
// Hardware support and CLI package provenance require separate qualification.
// Sets supports_graphics_mode when provided and graphics-mode is advertised.
bool ValidateHelperCliHelp(const std::string &help, std::string *error,
                           bool *supports_graphics_mode = nullptr);

// Runs --help in the same contained backend environment used for writes.
// App or launcher death cancels the operation and waits for backend cleanup.
bool QualifyHelperCli(std::shared_ptr<ManagedCommandRunner> runner,
                        const std::string &cli, int app, int launcher,
                        GError **error,
                        bool *supports_graphics_mode = nullptr);
}  // namespace legion_control
