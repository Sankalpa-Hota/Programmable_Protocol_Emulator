// DPI-C bridge: runs an embedded Python interpreter inside the simulation so the UVM scoreboards use
// the same reference model (sw/pemu/iss.py), assembler (sw/pemu/asm.py) and protocol helpers as the
// rest of the project. Three calls: run statements, evaluate an integer, evaluate a string.
#include <Python.h>
#include <cstdio>
#include <cstdlib>
#include <string>

static PyObject* g_main = nullptr;
static std::string g_str;

static void py_start() {
  if (g_main) return;
  Py_Initialize();
  PyObject* m = PyImport_AddModule("__main__");
  g_main = PyModule_GetDict(m);
  const char* root = getenv("PEMU_ROOT");
  std::string init = std::string("import sys\nsys.path.insert(0, '") + (root ? root : ".") + "/sw')\n"
                     "sys.path.insert(0, '" + (root ? root : ".") + "/tb/common')\n";
  PyRun_String(init.c_str(), Py_file_input, g_main, g_main);
}

static void py_fail(const char* what, const char* code) {
  fprintf(stderr, "PYTHON ERROR in %s: %s\n", what, code);
  PyErr_Print();
  fflush(stderr);
}

extern "C" int py_exec(const char* code) {
  py_start();
  PyObject* r = PyRun_String(code, Py_file_input, g_main, g_main);
  if (!r) { py_fail("py_exec", code); return 1; }
  Py_DECREF(r);
  return 0;
}

extern "C" long long py_eval_int(const char* expr) {
  py_start();
  PyObject* r = PyRun_String(expr, Py_eval_input, g_main, g_main);
  if (!r) { py_fail("py_eval_int", expr); return -1; }
  long long v = PyLong_AsLongLong(r);
  if (PyErr_Occurred()) { py_fail("py_eval_int (not an int)", expr); v = -1; }
  Py_DECREF(r);
  return v;
}

extern "C" const char* py_eval_str(const char* expr) {
  py_start();
  PyObject* r = PyRun_String(expr, Py_eval_input, g_main, g_main);
  if (!r) { py_fail("py_eval_str", expr); g_str = ""; return g_str.c_str(); }
  PyObject* s = PyObject_Str(r);
  g_str = PyUnicode_AsUTF8(s);
  Py_DECREF(s);
  Py_DECREF(r);
  return g_str.c_str();
}
