# Loads Brim's Now Playing library (path in $ARGV[0]) and runs it.
# See NowPlayingHelper.m.
use strict;
use DynaLoader;
my $library = DynaLoader::dl_load_file($ARGV[0], 0) or die "load failed\n";
my $symbol = DynaLoader::dl_find_symbol($library, "brim_stream") or die "symbol missing\n";
DynaLoader::dl_install_xsub("main::brim_stream", $symbol);
main::brim_stream();
