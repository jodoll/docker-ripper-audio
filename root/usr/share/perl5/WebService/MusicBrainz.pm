package WebService::MusicBrainz;
# Replacement for the upstream HTTP client, scoped to abcde-musicbrainz-tool:
# instead of querying musicbrainz.org, search() returns the lookup response
# that ripper.sh has already fetched (and cached) and hands over via the
# RIPPER_MB_JSON environment variable. The tool itself stays pristine, and
# no network request is made for tagging. JSON::PP is core perl.
use strict;
use warnings;
use JSON::PP;

# the tool requires WebService::MusicBrainz >= 1.0.4 at compile time
our $VERSION = '1.0.4';

sub new {
    my $class = shift;
    return bless {}, $class;
}

sub search {
    my ($self, %args) = @_;
    my $file = $ENV{RIPPER_MB_JSON}
        or die "RIPPER_MB_JSON is not set, cannot serve the MusicBrainz response\n";
    open my $fh, '<', $file
        or die "cannot read the MusicBrainz response $file: $!\n";
    local $/;
    my $json = <$fh>;
    close $fh;
    # utf8: the file holds UTF-8 bytes, decode() should produce character
    # strings so the tool writes proper UTF-8 tag data
    return JSON::PP->new->utf8(1)->decode($json);
}

1;
