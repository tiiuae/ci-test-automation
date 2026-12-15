{
  buildPythonApplication,
  fetchPypi,
  pylibftdi,
  setuptools,
}:
buildPythonApplication (finalAttrs: {
  pname = "drcontrol";
  version = "0.14";
  pyproject = true;
  build-system = [ setuptools ];
  dependencies = [ pylibftdi ];
  src = fetchPypi {
    inherit (finalAttrs) pname version;
    hash = "sha256-Nw5F10u1c9K/7rdDilYgpzjAScx45rdS0M+bhgeKB6E=";
  };
})
