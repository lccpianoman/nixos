# The "dusk" palette from the old desktop, kept for what still draws in a
# terminal: the bash prompt (bash.nix) and btop (home/btop.nix).
{
  colors = {
    # ===== Dusk =====
    # Violet-tinted ink with one warm accent. Low saturation everywhere except
    # `accent`, so the UI reads as calm surfaces with a single point of focus.

    base    = "#14121c";
    surface = "#1c1926";
    overlay = "#2a2639";
    muted   = "#6e6886";
    text    = "#ebe6f2";
    subtext = "#bdb5cf";

    # The one colour allowed to shout.
    accent  = "#efa88e";
  };

  # ===== Terminal hues =====
  # Pastels read flat as terminal text: plenty of brightness contrast, very
  # little saturation. These are the dusk hues (same OKLCH hue angle) pushed
  # to roughly the most chroma sRGB can show.
  terminal = {
    blue      = "#4a95fc";
    blueLight = "#7fb5fb";
    teal      = "#21e1c9";
    green     = "#82e16e";
    purple    = "#b078fc";
    red       = "#fc3270";
    redLight  = "#fc7b9a";
    orange    = "#fd951b";
    gold      = "#fec11e";
    pink      = "#fd6fcd";
  };

  # ===== Color helpers =====

  lib = {
    # "#rrggbb" -> "r;g;b" for truecolor ANSI escapes (bash prompt)
    ansiRgb = hex:
      let
        toInt = s:
          let
            digits = { "0"=0;"1"=1;"2"=2;"3"=3;"4"=4;"5"=5;"6"=6;"7"=7;"8"=8;"9"=9;
                       "a"=10;"b"=11;"c"=12;"d"=13;"e"=14;"f"=15;
                       "A"=10;"B"=11;"C"=12;"D"=13;"E"=14;"F"=15; };
            hi = digits.${builtins.substring 0 1 s};
            lo = digits.${builtins.substring 1 1 s};
          in hi * 16 + lo;
        r = builtins.substring 1 2 hex;
        g = builtins.substring 3 2 hex;
        b = builtins.substring 5 2 hex;
      in "${toString (toInt r)};${toString (toInt g)};${toString (toInt b)}";
  };
}
