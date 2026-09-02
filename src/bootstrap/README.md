# Bootstrap

Owns WinPE startup validation and hand-off to the technician launcher. Startup
commands and shell replacement are not implemented. This layer must remain
small, fail safely, and avoid storage mutations.
