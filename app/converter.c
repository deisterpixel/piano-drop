// Contents/MacOS/PianoDropConverter: runs one of the app's own Python scripts with the Python
// inside the bundle. A Mac App Store app may only start programs that are signed for the sandbox,
// so this small program takes the place of bin/python3.
//
// Usage: PianoDropConverter convert.py|listen.py [arguments]
#include <Python.h>
#include <libgen.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <string.h>

int main(int argc, char **argv) {
    char raw[PATH_MAX], real[PATH_MAX], home[PATH_MAX], packages[PATH_MAX], script[PATH_MAX];
    uint32_t size = sizeof raw;
    if (argc < 2 || strchr(argv[1], '/') || _NSGetExecutablePath(raw, &size) != 0 || !realpath(raw, real)) return 2;
    char *contents = dirname(dirname(real));
    snprintf(home, sizeof home, "%s/Resources/python", contents);
    snprintf(packages, sizeof packages, "%s/lib/python3.10", home);
    snprintf(script, sizeof script, "%s/Resources/app/%s", contents, argv[1]);

    PyConfig config;
    PyConfig_InitIsolatedConfig(&config);  // no environment variables, no user packages
    config.write_bytecode = 0;             // the bundle must stay as it was signed
    argv[1] = script;
    PyStatus status = PyConfig_SetBytesString(&config, &config.home, home);
    if (!PyStatus_Exception(status)) status = PyConfig_SetBytesString(&config, &config.program_name, real);
    if (!PyStatus_Exception(status)) status = PyConfig_SetBytesString(&config, &config.run_filename, script);
    if (!PyStatus_Exception(status)) status = PyConfig_SetBytesArgv(&config, argc - 1, argv + 1);
    config.parse_argv = 0;
    if (!PyStatus_Exception(status)) status = Py_InitializeFromConfig(&config);
    PyConfig_Clear(&config);
    if (PyStatus_Exception(status)) Py_ExitStatusException(status);
    return Py_RunMain();
}
