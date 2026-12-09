{
  iperf,
  imagemagick,
  ffmpeg,
  python3,
  robotframework-advancedlogging,
  robotframework-retryfailed,
  robotframework-seriallibrary,
  robotframework-debuglibrary,
  sshpass,
  stdenv,
  writeShellApplication,
}:
writeShellApplication {
  name = "ghaf-robot";
  runtimeInputs = [
    iperf
    imagemagick
    ffmpeg
    sshpass
    (python3.withPackages (ps: [
      # These are taken from nixpkgs
      ps.robotframework
      ps.requests
      ps.robotframework-sshlibrary
      ps.pyserial
      ps.pytz
      ps.pandas
      ps.pyscreeze
      ps.pytesseract
      ps.opencv4
      ps.evdev
      ps.matplotlib
      ps.rapidfuzz

      # These are taken from this flake
      robotframework-advancedlogging
      robotframework-retryfailed
      robotframework-seriallibrary
      robotframework-debuglibrary
    ]))
  ];
  text = ''
    # A shell script which runs Robot Framework in an environment where all the
    # required dependency Python modules are present.
    exec robot "$@"
  '';
}
