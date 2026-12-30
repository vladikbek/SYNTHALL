// The helper has no interactive interpreter, arbitrary module or script mode.
#define PY_SSIZE_T_CLEAN
#include <Python.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

extern PyObject* PyInit__synthall(void);

int main(void) {
    if (PyImport_AppendInittab("_synthall", PyInit__synthall) == -1) return 1;
    char executable[PATH_MAX], resolved[PATH_MAX], zip[PATH_MAX];
    uint32_t length = sizeof(executable);
    if (_NSGetExecutablePath(executable, &length) || !realpath(executable, resolved)) return 1;
    char* end = strrchr(resolved, '/');
    if (!end) return 1;
    *end = 0;
    if (snprintf(zip, sizeof(zip), "%s/../Resources/synthall.zip", resolved) >= (int)sizeof(zip)) return 1;
    if (access(zip, R_OK)) return 2;

    PyConfig config;
    PyConfig_InitIsolatedConfig(&config);
    config.module_search_paths_set = 1;
    config.site_import = 0;
    config.write_bytecode = 0;
    config.install_signal_handlers = 1;
    config.use_environment = 0;
    config.parse_argv = 0;
    config.configure_c_stdio = 1;
    wchar_t* path = Py_DecodeLocale(zip, NULL);
    if (!path || PyStatus_Exception(PyWideStringList_Append(&config.module_search_paths, path))) return 3;
    PyMem_RawFree(path);
    if (PyStatus_Exception(PyConfig_SetBytesString(&config, &config.program_name, executable)) ||
        PyStatus_Exception(PyConfig_SetString(&config, &config.run_module, L"worker")) ||
        PyStatus_Exception(Py_InitializeFromConfig(&config))) {
        PyConfig_Clear(&config);
        return 4;
    }
    PyConfig_Clear(&config);
    return Py_RunMain();
}
