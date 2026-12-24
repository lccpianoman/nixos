{
  lib,
  stdenv,
  fetchFromGitHub,
  fetchYarnDeps,
  fetchurl,
  autoPatchelfHook,
  ffmpeg-headless,
  makeWrapper,
  node-gyp,
  nodejs_22,
  openssl,
  python3,
  yarn,
  yarnConfigHook,
  yt-dlp,
}:

# Muse, the Discord music bot, built from source so it can be patched and so
# yt-dlp and ffmpeg come from nixpkgs (yt-dlp has to keep up with YouTube).
#
# To update: bump version, then fix src.hash, offlineCache.hash and, only if
# yarn.lock's @prisma/engines-version entries moved, the two engine commits.

let
  nodejs = nodejs_22;

  # nixpkgs carries only Prisma 6 and 7, and an engine must match its client
  # exactly, so these are upstream's own builds. Muse mixes two versions: the
  # client that runs inside the bot, and the CLI that applies migrations.
  # Commits are the suffix of @prisma/engines-version in yarn.lock.
  prismaEngine = commit: file: hash: fetchurl {
    url = "https://binaries.prisma.sh/all_commits/${commit}/debian-openssl-3.0.x/${file}.gz";
    inherit hash;
  };
  clientCommit = "b20ead4d3ab9e78ac112966e242ded703f4a052c";  # @prisma/client 4.16.0
  cliCommit    = "bf0e5e8a04cada8225617067eaa03d041e2bba36";  # prisma 5.21.1

  clientQueryEngine = prismaEngine clientCommit "libquery_engine.so.node" "sha256-6+yQIx+0jsxVH9t0ZkFJD9QCwUr1WfoLCq/70TZqWyM=";
  cliQueryEngine    = prismaEngine cliCommit    "libquery_engine.so.node" "sha256-PS9LHNj1WGh4WQO3FQWpX2tuUydLvfhrNJbO1WV4s6s=";
  cliSchemaEngine   = prismaEngine cliCommit    "schema-engine"           "sha256-zi6YFnbK4pLcQxd8OAVRI41ycNjRfZD6LTf8gTJruyU=";
in
stdenv.mkDerivation (finalAttrs: {
  pname   = "muse";
  version = "2.12.2";

  src = fetchFromGitHub {
    owner = "museofficial";
    repo  = "muse";
    tag   = "v${finalAttrs.version}";
    hash  = "sha256-IP8Aw6xaR8J9HvDzmNnoG8GkQqAZderuRlX9MJEneKM=";
  };

  # Playlists and artists on Spotify's 2026 API, and search through yt-dlp
  # instead of the YouTube Data API's 100 searches a day.
  patches = [ ./spotify-and-search.patch ];

  offlineCache = fetchYarnDeps {
    yarnLock = "${finalAttrs.src}/yarn.lock";
    hash     = "sha256-IfiSHG5xomifDT9x7G63ty7W8Mp61KY3YGvpfe+TUpo=";
  };

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
    node-gyp
    nodejs
    python3
    yarn
    yarnConfigHook
  ];
  buildInputs = [ openssl stdenv.cc.cc.lib ];

  env = {
    PRISMA_ENGINES_CHECKSUM_IGNORE_MISSING = "1";
    npm_config_nodedir = nodejs;
  };

  # yarnConfigHook installs with --ignore-scripts, so the one native module
  # that has to be compiled is built by hand here.
  buildPhase = ''
    runHook preBuild

    mkdir engines
    gunzip -c ${clientQueryEngine} > engines/libquery_engine-client.so.node
    gunzip -c ${cliQueryEngine}    > engines/libquery_engine-cli.so.node
    gunzip -c ${cliSchemaEngine}   > engines/schema-engine
    chmod +x engines/*
    autoPatchelf engines

    pushd node_modules/@discordjs/opus
    node ../node-pre-gyp/bin/node-pre-gyp install --build-from-source
    rm -rf build-tmp-* deps
    popd

    # fs-capacitor buffers the audio through a temp file, and a read that hits
    # EOF just as a write lands misses that write's event: it then stalls until
    # the next one, or drops the last chunk if there is none. Read again
    # whenever the writer is already ahead. Muse's tests hit this on calliope.
    substituteInPlace node_modules/fs-capacitor/dist/index.js --replace-fail \
      'if (this._writeStream._writableState.finished) {' \
      'if (this._pos < this._writeStream._pos) { this._read(n); return; }
            if (this._writeStream._writableState.finished) {'

    PRISMA_QUERY_ENGINE_LIBRARY=$PWD/engines/libquery_engine-cli.so.node \
    PRISMA_SCHEMA_ENGINE_BINARY=$PWD/engines/schema-engine \
      node_modules/.bin/prisma generate
    node_modules/.bin/tsc

    runHook postBuild
  '';

  doCheck = true;
  checkPhase = ''
    runHook preCheck
    PRISMA_QUERY_ENGINE_LIBRARY=$PWD/engines/libquery_engine-client.so.node \
    PRISMA_SCHEMA_ENGINE_BINARY=$PWD/engines/schema-engine \
      node_modules/.bin/vitest run
    runHook postCheck
  '';

  installPhase = ''
    runHook preInstall

    # Drop the dev dependencies, and the binaries for other platforms that
    # yarnConfigHook's --ignore-platform pulls in. Kept back by hand: the
    # generated client, the compiled opus module, and the prisma CLI, which is
    # a dev dependency upstream but is what applies migrations at start.
    mkdir keep
    mv node_modules/.prisma node_modules/prisma node_modules/@discordjs/opus keep/
    cp -r node_modules/@prisma keep/@prisma
    yarn install --production --offline --frozen-lockfile --ignore-engines \
      --ignore-scripts --no-progress --non-interactive
    rm -rf node_modules/{.prisma,prisma,@prisma,@discordjs/opus}
    mv keep/{.prisma,prisma,@prisma} node_modules/
    mv keep/opus node_modules/@discordjs/
    ln -sf ../prisma/build/index.js node_modules/.bin/prisma
    rm -rf node_modules/@snazzah/davey-*-musl engines/libquery_engine-cli.so.node \
      node_modules/.prisma/client/libquery_engine-cli.so.node

    mkdir -p $out/lib/muse
    cp -r dist engines migrations node_modules package.json schema.prisma $out/lib/muse/

    makeWrapper ${lib.getExe nodejs} $out/bin/muse \
      --add-flags "--enable-source-maps $out/lib/muse/dist/scripts/migrate-and-start.js" \
      --chdir $out/lib/muse \
      --set PRISMA_QUERY_ENGINE_LIBRARY $out/lib/muse/engines/libquery_engine-client.so.node \
      --set PRISMA_SCHEMA_ENGINE_BINARY $out/lib/muse/engines/schema-engine \
      --prefix PATH : ${lib.makeBinPath [ ffmpeg-headless nodejs openssl yt-dlp ]}

    runHook postInstall
  '';

  meta = {
    description = "Self-hosted Discord music bot";
    homepage    = "https://github.com/museofficial/muse";
    license     = lib.licenses.mit;
    mainProgram = "muse";
    platforms   = [ "x86_64-linux" ];
  };
})
