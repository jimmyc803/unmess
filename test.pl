#!/usr/bin/perl
# Runs unmess against a throwaway home folder. Usage: perl test.pl
use strict;
use warnings;
use utf8;
use Digest::SHA qw(sha1_hex);
use Encode qw(encode);
use File::Find;
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use FindBin;
use HTTP::Tiny;
use JSON::PP;
use Test::More;

my $home = tempdir(CLEANUP => 1);
my $http = HTTP::Tiny->new(timeout => 60);
my ($pid, $base);

sub start {
    $pid = open my $out, '-|', $^X, "$FindBin::Bin/unmess", '--root', $home, '--no-open' or die $!;
    while (<$out>) { if (m{(http://\S+)}) { $base = $1; last } }
    our $keep = $out;
}
sub stop { kill TERM => $pid; waitpid $pid, 0; $pid = 0 }
END { my $code = $?; kill TERM => $pid if $pid; $? = $code }
sub put {
    my ($path, $text) = @_;
    my $full = "$home/" . encode('UTF-8', $path);
    make_path($full =~ m{(.*)/});
    open my $fh, '>', $full or die "$full: $!";
    print $fh $text // encode('UTF-8', $path);
    close $fh;
    utime time - 100, time - 100, $full;
}
sub snapshot {
    my %seen;
    find({ no_chdir => 1, wanted => sub {
        return if m{^\Q$home\E/Library};
        my $rel = substr $_, length $home;
        if (-l) { $seen{$rel} = 'link ' . readlink; return }
        if (-d) { $seen{$rel} = 'dir'; return }
        open my $fh, '<', $_ or die; local $/; $seen{$rel} = <$fh>;
    } }, $home);
    return \%seen;
}
sub get { my $r = $http->get($base . $_[0]); $r->{success} or die $r->{content}; decode_json($r->{content}) }
sub post { my $r = $http->post($base . $_[0], { content => encode_json($_[1] || {}) }); $r->{success} or die $r->{content}; decode_json($r->{content}) }
sub listing { +{ map { ("$_->{place}/$_->{name}" => $_) } map { @{ $_->{files} } } @{ get('scan')->{places} } } }
sub sort_all { post('sort', { items => [ map { +{ id => $_->{id}, cat => $_->{cat} } } grep { $_->{cat} } values %{ listing() } ] }) }

put('Desktop/Screenshot 2026-01-01 at 1.00.00 PM.png');
put('Desktop/Screen Recording 2026.mov');
put('Desktop/photo.HEIC');
put("Desktop/it's \"odd\" \$(name) & 日本é.pdf");
put("Desktop/line\nbreak.txt");
put('Desktop/script.py');
put('Documents/old.zip');
put('Desktop/noextension');
put('Desktop/.hidden.png');
put('Desktop/My Project/inside.png');
put('Desktop/page.pdf');
put('Desktop/page_files/style.css');
put('Downloads/report.pdf', 'new');
put('Downloads/Sorted/PDFs/report.pdf', 'already here');
put('Downloads/movie.mp4.crdownload');
put('Downloads/song.mp3');
put('Documents/.git/HEAD');
put('Documents/notes.txt');
symlink 'photo.HEIC', "$home/Desktop/link.png";
my $before = snapshot();

start();
my $plan = listing();
is $plan->{'Desktop/Screenshot 2026-01-01 at 1.00.00 PM.png'}{cat}, 'Screenshots', 'screenshot';
is $plan->{'Desktop/Screen Recording 2026.mov'}{cat}, 'Screen Recordings', 'screen recording';
is $plan->{'Desktop/photo.HEIC'}{cat}, 'Images', 'extension case ignored';
is $plan->{'Desktop/script.py'}{cat}, '', 'code left alone';
is $plan->{'Desktop/noextension'}{cat}, '', 'unknown left alone';
is $plan->{'Desktop/page.pdf'}{cat}, '', 'saved page stays with its folder';
ok $plan->{'Downloads/movie.mp4.crdownload'}{busy}, 'unfinished download is busy';
ok !exists $plan->{'Desktop/.hidden.png'}, 'hidden file not listed';
ok !exists $plan->{'Desktop/link.png'}, 'symlink not listed';
ok !exists $plan->{'Documents/notes.txt'}, 'code project skipped';
is_deeply snapshot(), $before, 'scanning changes nothing';

my $r = sort_all();
is $r->{moved}, 7, 'moved seven';
is_deeply $r->{problems}, [], 'no problems';
my $after = snapshot();
is $after->{'/Downloads/Sorted/PDFs/report.pdf'}, 'already here', 'existing file not overwritten';
is $after->{'/Downloads/Sorted/PDFs/report 2.pdf'}, 'new', 'clash renamed';
ok exists $after->{'/Desktop/My Project/inside.png'}, 'folder contents untouched';

stop();
start();
is get('scan')->{last}{files}, 7, 'undo survives a restart';
put('Desktop/Sorted/.DS_Store');
is post('undo')->{restored}, 7, 'restored seven';
is_deeply snapshot(), $before, 'everything exactly as it was';
is get('scan')->{last}, undef, 'nothing left to undo';

# Two sorts, undone newest first.
sort_all();
my $middle = snapshot();
put('Downloads/song.mp3', 'second song');
my $second = snapshot();
sort_all();
post('undo');
is_deeply snapshot(), $second, 'second sort undone alone';
$r = post('undo');
my $end = snapshot();
is $end->{'/Downloads/song.mp3'}, 'second song', 'undo does not overwrite a newer file';
is $end->{'/Downloads/song 2.mp3'}, 'Downloads/song.mp3', 'the older one comes back beside it';
like $r->{problems}[0], qr/name was taken/, 'and says so';

# A file deleted, and one added by the user, between sort and undo.
sort_all();
unlink "$home/Desktop/Sorted/Images/photo.HEIC";
put('Desktop/Sorted/Images/mine.png');
$r = post('undo');
like "@{ $r->{problems} }", qr/photo\.HEIC was moved or deleted/, 'missing file reported';
ok -e "$home/Desktop/Sorted/Images/mine.png", 'folder with user files kept';

# A cut-off log line and an unmoved file, as a crash would leave.
my ($log) = "$home/Library/Application Support/Unmess/000099.jsonl";
open my $fh, '>', $log or die;
print $fh encode_json({ src => "$home/Desktop/script.py", dst => "$home/Desktop/Sorted/Other/script.py" }), "\n{\"src\":\"/x";
close $fh;
my $crash = snapshot();
is_deeply post('undo'), { restored => 0, problems => [] }, 'interrupted sort undoes cleanly';
is_deeply snapshot(), $crash, 'and moves nothing';

# Quick Look hangs on zip files, so they must be skipped.
rename "$home/Documents/.git", "$home/Documents/git";
my $asked = time;
is $http->get($base . 'thumb/' . listing()->{'Documents/old.zip'}{id})->{status}, 404, 'no preview for a zip';
ok time - $asked < 3, 'and no waiting for one';

put('Desktop/web.js', "<script>& plain words here \x01\xff\nsecond line");
my $preview = $http->get($base . 'thumb/' . listing()->{'Desktop/web.js'}{id});
is $preview->{headers}{'content-type'}, 'image/svg+xml', 'plain text gets its own preview';
like $preview->{content}, qr/&lt;script>&amp;[^\x01]*<.*second line/, 'with its contents escaped';

# Bad input.
my $id = listing()->{'Desktop/script.py'}{id};
is post('sort', { items => [ { id => $id, cat => '../../evil' } ] })->{moved}, 0, 'unknown category refused';
is post('sort', { items => [ { id => 'nope', cat => 'Images' } ] })->{moved}, 0, 'unknown file refused';
(my $bad = $base) =~ s{/[0-9a-f]+/$}{/wrong/scan};
is $http->get($bad)->{status}, 403, 'wrong token refused';

mkdir "$home/elsewhere";
rename "$home/Downloads/Sorted", "$home/kept";
symlink "$home/elsewhere", "$home/Downloads/Sorted";
sort_all();
is_deeply [ glob "$home/elsewhere/*" ], [], 'never sorts through a symlink';

stop();
done_testing;
