use strict;
use warnings;
no warnings 'recursion';
use feature qw "switch say";
use Carp qw(shortmess);
use List::Util qw(max min first);
no if $] >= 5.018, warnings => "experimental::smartmatch";
use File::Basename;
use File::Spec;
use Cwd;
use Getopt::Long;
use Data::Dumper;
use Time::Piece;
use Time::HiRes qw(gettimeofday tv_interval time);
# use Carp qw(cluck confess longmess);

my $basefile;
my $basedir;
my $basesuff;

my $nzogps = "nzopengps";
my $maxlbl = 3;
my $comment;
my @roadsh;
my @polygons;
my @namesnot2index;
my %bylinzid;
my %bylinznumbid;
my $byid;
my %nodenets;
my %corenodes;
my %bynodid;
my $nodsdone;
my $isborder;
my %nodsleft;
my @noddata;
my @restrictions;
my %nocore;
my %noreturn;
my %restrictbynod;
my %slownodes;
my %nowayback;
my %noexpectedroute;
my $gpxfile;

my %csvroadname;
my %csv_x;
my %csv_y;

my $colourcnt = 0;
my @colours = (
	'Black',
	'DarkRed',
	'DarkGreen',
	'DarkYellow',
	'DarkBlue',
	'DarkMagenta',
	'DarkCyan',
	'LightGray',
	'DarkGray',
	'Red',
	'Green',
	'Yellow',
	'Blue',
	'Magenta',
	'Cyan',
	'White');

my %debug = (
	sbid			=> 0,
	dumpid3			=> 0,
	readfile		=> 0,
	routecheck		=> 0,
	lnidcheck		=> 0,	# >0 is basic >1 is dump
	unnumbered		=> 0,
	addnode			=> 0,
	numberedid0		=> 0,
	rblvlchk		=> 0,
	numpresent		=> 0,
	emit_GPXtrk		=> 0,
	traverse_route	=> 0,
);

my %cmdopts=(gpx => '*',linzid => 1,);

my %roadtype = (
	1 => "Major Hwy",
	2 => "Prcpl Hwy",
	3 => "Other Hwy",
	4 => "Arterial",
	5 => "Collector",
	6 => "Residential",
	7 => "Alleyway",
	8 => "Hwy Ramp LS",
	9 => "Hwy Ramp HS",
	10 => "Unpaved Rd",
	11 => "Connector",
	12 => "Roundabout",
	22 => "Walkway",
);

my %polytype = (
	0    => "--Unknown--  ",
	0x1  => "Large Urban  ",
	0x2  => "City Area    ",
	0x4  => "Military Area",
	0x5  => "Parking lot  ",
	0x6  => "Parking Bldg ",
	0x7  => "Airport      ",
	0x8  => "Shopping Cntr",
	0x9  => "Marina       ",
	0xa  => "School/Uni	  ",
	0xb  => "Hospital     ",
	0xc  => "Industrial   ",
	0xe  => "Airport Runwy",
	0x13 => "Building     ",
	0x17 => "City Park    ",
	0x18 => "Golf Course  ",
	0x19 => "Sporting Area",
	0x1a => "Cemetery     ",
	0x28 => "Sea/Ocean    ",
	0x3c => "Large Lake   ",
	0x3d => "Large Lake   ",
	0x33 => "Medium Lake  ",
	0x40 => "Small Lake   ",
	0x41 => "Smallish Lake",
	0x42 => "Major Lake   ",
	0x43 => "Major Lake   ",
	0x44 => "Large Lake   ",
	0x46 => "Major Lake   ",
	0x4a => "Map Selection",
	0x47 => "Large River  ",
	0x48 => "Medium River ",
	0x4E => "Plantation   ",
	0x50 => "Forest       ",
	0x51 => "Wetland/Swamp",
);


sub parsenums{
	my $na = shift;
	my @nums = @_;
	my @num1;
	my $i;

	for ($i=0; $i<$#nums;$i+=2) { #even elements only, since odd ones are index
		@num1 = split /,/,$nums[$i+1];	
		if ($#num1 != 6){
			print "Error: odd number of parameters ($#num1) in numbers line: $nums[$i+1]\n";
			return;
		} else {
#			na[i] contains 7 node vals (index into coords, LHType,LHStart,LHEnd,RHType,RHStart,RHEnd, index,num string
			push @$na,[@num1,$i/2+1,$nums[$i+1]];
		}
	}
}


sub parsenods{
	my $na = shift;
	my $x = shift;
	my $y = shift;
	my @nods = @_;
	my @nod1;
	my $i;
	
	for ($i=0; $i<$#nods;$i+=2) { #even elements only, since odd ones are index
		@nod1 = split /,/,$nods[$i+1];	
		if ($#nod1 != 2){
			print "Error: odd number of parameters ($#nod1) in nodes line: $nods[$i+1]\n";
			return;
		} else {
#			print "adding: @nod1,$$x[$nod1[0]],$$y[$nod1[0]]\n";
#			na[i]contains index into coords, node id, is_external, lon, lat
			push @$na,[@nod1,$$x[$nod1[0]],$$y[$nod1[0]]];
		}
	}
}


sub do_header {
	my $lblcfnd = 0;
	my $codepg = -1;
	while (<>){
		if (/^LblCoding=9/i) {
			$lblcfnd = 1;
		}
		if (/^CodePage=(1252)/i) {
			$codepg = $1;
		}
		if (/^\[END-IMG ID\]$/)	{ #end of header
			last;
		}
	}
	if (!$lblcfnd) {
		print "\nError: LblCoding=9 not found in header\n\n";
	}
	if ($codepg == -1) {
		print "\nError: No CodePage found in header\n\n";
	} else {
		if ($codepg != 1252) {
			print "\nError: Odd CodePage: $codepg found in header\n\n";
		}
	}
}

sub do_restrict {
	my $nod;
	my @trafpts;
	my @trafrds;
	my %thisrestrict;

	while (<>) {
		if (/^Nod=(\d*)$/) {
			$nod = $1;
			next;
		}
		if (/^TraffPoints=(.*)$/) {
			@trafpts = split(/,/,$1);
			next;
		};
		if (/^TraffRoads=(.*)$/) {
			@trafrds = split(/,/,$1);
			next;
		};

		if (/^\[END-Restrict\]$/)	{ #end of def - collect everything up and exit
			%thisrestrict = (
				nod		=> $nod,
				trafpts		=> \@trafpts,
				trafrds		=> \@trafrds,
			);
			push @restrictions, \%thisrestrict;
			last;
		}
		print "Strange line in Restriction:\n\tLine $. is $_\n";
	}
}

sub do_polygon {
	my $type;		#1
	my @label;		#2
	my $endlevel = 0;	#3
	my $cityidx;	#4
	my $lineno = $.;	#7
	my @data;
	my $coordstr;
	my @coords;
	my @x;	#9
	my @y;	#10
	my %thispoly;
	my @nods;	#11
	my $i;

	while (<>){
		if (/^Type=(.*)$/)			{ $type = $1 };
		if (/^Label([23]?)=(.*)$/)	{ $label[$1?$1-1:0] = $2 };
		if (/^EndLevel=(.*)$/)		{ $endlevel = $1 };
		if (/^CityIdx=(.*)$/)		{ $cityidx = $1 };

		if (/^Data(\d+)=(.*)$/)	{ # bit of work here...
			my $level = $1;
			my $coordstr = $2;
			if (! ($coordstr =~ s/^\(// )){
				print "Error - leading ( not found in coords- line $.\n";
			}
			if (! ($coordstr =~ s/\)$// )){
				print "Error - trailing ( not found in coords- line $.\n";
			}
			$coordstr =~ s/\),\(/\#/g;
			@coords = split(/\#/,$coordstr);
			for (@coords){
				if (/^(-*\d+\.\d+),(-*\d+\.\d+)$/){
					push @x,$1;
					push @y,$2;
				} else {
					print "invalid coord: $_ line $.\n";
				}
			}
		}

		if (/^\[END\]$/)	{ #end of def - collect everything up and exit
			%thispoly = (
				comment		=> $comment,
				type		=> $type,
				label		=> \@label,
				endlevel	=> $endlevel,
				cityidx		=> $cityidx,
				lineno		=> $lineno,
				x			=> \@x,
				y			=> \@y,
			);

#			push @polygons,[$comment,$type,\@label,$endlevel,$cityidx,$lineno,\@x,\@y];
			push @polygons, \%thispoly;
			last;
		}
	}
}

sub do_polyline{
#
# comments are just stored for now. IDs are parsed into the data structure in id_check later.
#
	my $comment = shift;	#0
	my $type;		#1
	my @label;		#2
	my $endlevel = 0;	#3
	my $cityidx;	#4
	my $roadid;		#5
	my $routeparam;	#6
	my $lineno = $.;	#7
	my @dummy=(-1,-1,-1);	#8
	my @linzid=(-1,-1,-1);	#18
	my $linznumbid=-1;	#19
	my @data;
	my @numbers; #for now?
	my $coordstr;
	my @coords;
	my @x;	#9
	my @y;	#10
	my @nods;	#11
	my $numnum = 0;	#14
	my $dirindicator;	#16
	my $autonum = -1; #17
	my $dontfind = 0; #20
	my @numarray;
	my @nodarray;
#	my $i;
	my %thisrd;

	while (<>){
		if (/^Type=(.*)$/)			{ $type = $1 };
		if (/^Label([23]?)=(.*)$/)	{ $label[$1?$1-1:0] = $2 };
		if (/^EndLevel=(.*)$/)		{ $endlevel = $1 };
		if (/^CityIdx=(.*)$/)		{ $cityidx = $1 };
		if (/^RoadID=(.*)$/)		{ $roadid = $1 };
		if (/^RouteParam=(.*)$/)	{ $routeparam = $1 };
		if (/^DirIndicator=(.*)$/)	{ $dirindicator = $1 };
		if (/^DontFind=Y$/)			{ $dontfind = 1 };
		

		if (/^Numbers(\d+)=(.*)$/)	{ 
			push @numbers,($1,$2);
			if ($1 > $numnum) {$numnum = $1} 
		}
		if (/^Nod(\d+)=(.*)$/)	{ push @nods,($1,$2)};
		if (/^Data(\d+)=(.*)$/)	{ # bit of work here...
			my $level = $1;
			my $coordstr = $2;
			if (! ($coordstr =~ s/^\(// )){
				print "Error - leading ( not found in coords- line $.\n";
			}
			if (! ($coordstr =~ s/\)$// )){
				print "Error - trailing ( not found in coords- line $.\n";
			}
			$coordstr =~ s/\),\(/\#/g;
			@coords = split(/\#/,$coordstr);
			for (@coords){
				if (/^(-*\d+\.\d+),(-*\d+\.\d+)$/){
					push @x,$1;
					push @y,$2;
				} else {
					print "invalid coord: $_ line $.\n";
				}
			}
		}
		if (/^\[END\]$/)	{ #end of def - collect everything up and exit
			for my $i (@label) {
				if ( defined $1 ) { $i=~s/~\[0x[[:xdigit:]]+\]/SH/};
			}
			parsenums(\@numarray,@numbers);
			parsenods(\@nodarray,\@x,\@y,@nods);
			
			%thisrd = (
				lineno		=> $lineno,
				comment		=> $comment,
				type		=> $type,
				label		=> \@label,
				endlevel	=> $endlevel,
				cityidx		=> $cityidx,
				roadid		=> $roadid,
				x			=> \@x,
				y			=> \@y,
				numarray	=> \@numarray,
				nods		=> \@nods,
				numnum		=> $numnum,
				nodarray	=> \@nodarray,
				dirindic	=> $dirindicator,
				autonum		=> $autonum,
				routeparam	=> $routeparam,
				linzid		=> \@linzid,
				linznumbid	=> $linznumbid,
				dontfind	=> $dontfind
			);

			push @roadsh,\%thisrd;

#			push @roads,[$comment,$type,\@label,$endlevel,$cityidx,$roadid,$routeparam,$lineno,\@dummy,\@x,\@y,\@numarray,\@nods,$label2,$numnum,\@nodarray,$dirindicator,$autonum,\@linzid,$linznumbid,$dontfind];
#			-------------0--------1-------2-----3---------4--------5-------6-----------7--------8------9---10--11---------12----13------14-------15---------16-----------17-------18-------19
			last;
		}
	}
}


sub do_poi {
}


sub dump_id3 {
	my $ridptr = shift;
	my $nodno = shift;
	my $nodn2 = shift;
	if ($debug{dumpid3}) { print "dump_id3: $ridptr, $nodno, $nodn2\n" }

	my @x = @{$ridptr->{x}};
	my @y = @{$ridptr->{y}};
	my $roadname = $ridptr->{label}[0] || "unnamed";
#	my $i;

	for my $i (1..2) {
		if ($ridptr->{label}[$i]){
			$roadname .= " / " . $ridptr->{label}[$i];
		}
	} 

	if ( not defined $nodno ) {
		print shortmess();
		return;
	}

	if ( $nodn2 < 0 ){
		print "Road is $roadname, Line $ridptr->{lineno}, Coord is\t$x[$nodno],$y[$nodno]\n";
	} else {
		print "Road is $roadname, Line $ridptr->{lineno}, Coords are $x[$nodno],$y[$nodno] and\t$x[$nodn2],$y[$nodn2]\n";
	}
}


sub dump_poly2 {
	my $pidptr = shift;
	my $ptype;
	my $ptypename;
	my $nodno = shift;
	my $nodn2 = shift;
	if ($debug{'dumppoly2'}) { print "dump_poly2: $pidptr, $nodno, $nodn2\n" }
#	my $polyhp = @$pidptr;
	my @x = @{$pidptr->{x}};
	my @y = @{$pidptr->{y}};
my $polyname = $pidptr->{label}[0] || "unnamed";
	my $i;
	my $space = '';
	$ptype = hex($pidptr->{type});
	if ( $ptype < 0x10 ) { $space = ' '; }
	$ptypename = $polytype{$ptype} || $polytype{0};
	if ( not defined $nodno ) {
		print shortmess();
		return;
	}
	if ( $nodn2 < 0 ){
		print "$ptype$space/$ptypename Polygon is $polyname, Line $pidptr->{lineno}, Coord is\t$x[$nodno],$y[$nodno]\n";
	} else {
		print "$ptype$space/$ptypename Polygon is $polyname, Line $pidptr->{lineno}, Coords are $x[$nodno],$y[$nodno] and\t$x[$nodn2],$y[$nodn2]\n";
	}
}


sub id_check {
#	my $roadhp;
	my $cmt;
	my @lines;
#	my $line;
	my $autonum;
	my $ancnt;
	my $noancnt;
	my $lnidcnt;
#	my $i;
#
# parse comments, set linzid, count autonumber lines, check for errors
#
	print "Check for valid linzids...\n";
#	print Dumper(@roadsh);
	for my $roadhp (@roadsh) {
		$cmt = $roadhp->{comment};
		@lines = split/\n/,$cmt;
		$autonum = 0;
		for my $line (@lines){
#			print "comment line is: $line\n";

			if ($line=~/^linzid([23]?)=(\d+)/) {
				my $i = $1?$1-1:0;	#set id value - none->0
				if ($roadhp->{linzid}[$i]==-1){
					$roadhp->{linzid}[$i]=$2;
				} else {
					if ($2==$roadhp->{linzid}[$i]){
						print "Warning: multiple copies of same linzid${1}\n";
					} else {
						print " * Error: multiple linzid${1}s $2,$roadhp->{linzid}[$i]\n";
					}
					dump_id3($roadhp,0,-1);
					print "\n";
				}
			}
			else {
				if ($line=~/linzid=/i) {
					print "Warning: odd linzid definition: $line\n";
					dump_id3($roadhp,0,-1);
					print "\n";
				}
			}

			if ($line=~/^linznumbid=(\d+)/) {
				if ($roadhp->{linznumbid}==-1){
					$roadhp->{linznumbid}=$1;
					$lnidcnt++;
				} else {
					if ($1==$$roadhp->{linznumbid}){
						print "Warning: multiple copies of same linznumbid${1}\n";
					} else {
						print " * Error: multiple linznumbids $1,$roadhp->{linznumbid}\n";
					}
					dump_id3($roadhp,0,-1);
					print "\n";
				}
			}
			else {
				if ($line=~/linznumbid=/i) {
					print "Warning: odd linznumbid definition: $line\n";
					dump_id3($roadhp,0,-1);
					print "\n";
				}
			}

			if ($line=~/Auto-numbered=(\d+)/){
				if ($roadhp->{autonum}==-1){
					$roadhp->{autonum}=$1;
					$autonum = 1;
				} else {
					print "Warning: multiple Autonumber lines\n";
					dump_id3($roadhp,0,-1);
				}
			}
		}

		if ($roadhp->{linzid}[0]==-1){
			for my $i (2..$maxlbl){
				if ($roadhp->{linzid}[$i-1]!=-1){
					print "Warning: linzid$i is set, but linzid is not\n";
					dump_id3($roadhp,0,-1);
				}
			}
		}

		$autonum ? $ancnt++ : $noancnt++;
	}
	print sprintf "%s roads autonumbered, %s roads manually numbered, %s roads with linznumbids.\n", $ancnt ? $ancnt : "No", $noancnt ? $noancnt : "no", $lnidcnt ? $lnidcnt : "no";
}

sub sort_by_id {
#
# must call id_check first to populate linzid field
# this populates @bylinzid and @bylinznumbid
#
	my $linzid;
	my $linznumbid;
#	my $idn;
	my $i = 0;
	
	if ($debug{'sbid'}){print "Sort By ID\n"};
	for my $roadhp (@roadsh) {
		for my $idn (0..$maxlbl-1){
			$linzid = $roadhp->{linzid}[$idn];
			$linznumbid = $roadhp->{linznumbid};

			if (($idn == 0) || ($linzid!=-1)){ 
				if (exists($bylinzid{$linzid})){
					if ($debug{'sbid'}){print "in sbid - another road for linzid $linzid\n"};
					push(@{$bylinzid{$linzid}},[$i,$idn]);
				} else {
					if ($debug{'sbid'}){print "in sbid - new linzid $linzid\n"};
					$bylinzid{$linzid}[0]=[$i,$idn];
				}
				if ($linznumbid > 0) {
					if ($linzid == 0){
						print "Error: Linznumbid $linznumbid on linzid=0 road\n";
						dump_id3($roadhp,0,-1);
					}
					if (exists($bylinznumbid{$linzid}{$linznumbid})){
						if ($debug{'sbid'}){print "in sbid - another road for linzid $linzid\n"};
						push(@{$bylinznumbid{$linzid}{$linznumbid}},[$i,$idn]);
					} else {
						if ($debug{'sbid'}){print "in sbid - new linzid $linzid\n"};
						$bylinznumbid{$linzid}{$linznumbid}[0]=[$i,$idn];
					}
				}
			}
		}
		$i++;
	}
}


sub nolinzidset {
	my $type;
	my $dec;
	
	print "Check for roads with no linzid set...";
	if ( exists($bylinzid{-1})){
		print "\n"; # keep the 'none found' on the same line
		my @nolinzid = @{$bylinzid{-1}};
		for my $j (@nolinzid){
			# print "nolinzidset: j is $j\n";
			$type = $roadsh[$j->[0]]->{type};
			$dec = oct($type);
			if ( $dec <= oct("0xC")) {	#<+roundabout
				if ( defined $roadsh[$j->[0]]->{label}[0] && $roadsh[$j->[0]]->{label}[0] ne "") {
					print "Type is $type/$roadtype{$dec}, ";
					dump_id3($roadsh[$j->[0]],0,-1);
				}
			}
		}
	} else {
		print "none found\n"; #bug? Never appears...
	}
}


sub dump_by_id{
	while( my( $key, $value ) = each( %{$byid} ) ) {
		for my $j (@$value){
			my $lbl = $roadsh[$j->[0]]->{label}[0] ? $roadsh[$j->[0]]->{label}[0] : "-blank-";
			print "$key is - $j->[0] - $lbl $roadsh[$j->[0]]->{roadid}\n";
		}
		print "\n";
	}
}


sub dump_by_roadid {
	my $rid = shift;
	my $all = ! defined $rid;

	print sprintf "Dump by RoadID (%s)\n",$all ? "all" : $rid;
	
	for (@roadsh) {
		my @x; my @y;
		my @numbers;
#		my $anum;
		my @nods; 
#		my $i;
		my $id;
		my $label;
		
		$id = $$_->{linzid};
		my @slice =($id->[0],$id->[1],$id->[2]);
		$label = $$_[2][0] ? $$_[2][0] : "(none)";
		if ($all or ( grep /$rid/,@slice) or (grep /$rid/,$label)){
			print "\{\n";
				print "\tType:      $$_[1]";
				if ( defined $roadtype{hex($$_[1])} ){ print  "- $roadtype{hex($$_[1])}\n"} else { print "\n" }
				print sprintf "\tLabel:     $label\n";
				for my $i(2..3) {
					if (defined $$_[2][$i-1] ){
						print "\tLabel$i:    $$_[2][$i-1]\n";
					}
				}	
				print "\tEndLevel:  $$_[3]\n";
				print sprintf "\tCityIdx:   %s\n", $$_[4] ? $$_[4] : "(none)";
				print sprintf "\tRoadId:    %s\n", $$_[5] ? $$_[5] : "(none)";
				print sprintf "\tRoutePrm:  %s\n", $$_[6] ? $$_[6] : "(none)";
				print "\tLine No:   $$_[7]\n";
				print "\tlinzid:    $$_[18][0]\n";
				for my $i(2..3) {
					if ($$_[18][$i-1]>=0){
						print "\tlinzid$i:   $$_[18][$i-1]\n";
					}
				}
				print "\tlinznumbid: $$_->{linznumbid}\n";
				print "\tNumnum:    $$_[14]\n";
				print sprintf "\tDirindic:  %s\n", $$_[16] ? $$_[16] : "-";
				print "\tComment:\n";
				for ( split/\n/,$$_[0]){
					print "\t\t$_\n";
				}
				print "\tData:\n";
					@x = @{$$_[9]};
					@y = @{$$_[10]};
					for (my $i=0;$i<$#x;$i++){
						print "\t\t$x[$i],$y[$i]\n";
					}
				print "\tNumbers:\n";
					@numbers = @{$$_[11]};
					if ( @numbers ) {
						for my $anum (@numbers) {
							print "\t\t";
							for (@{$anum}){
								print; print "   ";
							}
							print "\n";
						}
					}
				print "\tNods:\n";
					@nods = @{$$_[12]};
					for (my $i=0;$i<$#nods/2;$i++){
						print "\t\t$nods[$i*2]: $nods[$i*2+1]\n";
					}
			print "\}\n";
		}
	}
}

sub dump_nodarray{
	my $na = shift;

	for my $nod (@$na){
		for my $v(@$nod){
			print "\t$v";
		}
		print "\n";
	}
}

sub routing_check {
	my @routeprm;
	my $diri;
	my $dirr;
	my $roundabout;
	my $motorway;
	my $walkway;
	my $speed7;

	print "Check correct routing: roundabouts 1-way, walkways=no cars, motorways=no bikes/peds, no speed 7\n";
	for my $roadhp(@roadsh) {
		if ($debug{'routecheck'}){ print sprintf "in routing_check. Road is %s\n", $roadhp->{label}[0] ? $roadhp->{label}[0] : "(unnamed)"}

		$motorway   = (oct($roadhp->{type})==0x1);
		$walkway    = (oct($roadhp->{type})==0x16);
		$roundabout = (oct($roadhp->{type})==0xc);

		if ( defined $roadhp->{routeparam}) { 
			if ($debug{'routecheck'}){ print sprintf "routing_check: it has routing\n"}
			@routeprm = split /,/,$roadhp->{routeparam};
			$speed7 =(oct($routeprm[0])==0x7);
			$dirr = $routeprm[2];
		} else {
			undef $dirr;
			undef $speed7;
		}

		$diri = $roadhp->{dirindic};

		if ($diri and !$dirr) {
			print "Warning - road has dirindicator set, but routing is not one-way\n";
			dump_id3($roadhp,0,-1); 
			print "\n";
		}
		if ($dirr and !$diri) {
			print "Warning - road has one-way routing but dirindicator is not set\n";
			dump_id3($roadhp,0,-1); 
			print "\n";
		}

		if ($speed7) {
			print "Warning - road has no speed limit (speed 7) set\n";
			dump_id3($roadhp,0,-1); 
			print "\n";
		}

		next if !$motorway and !$walkway and !$roundabout;
		if ($roundabout) {
			if (!$dirr and !$diri){
				print "Error - roundabout does not have both dirindicator and one-way routing set\n";
				dump_id3($roadhp,0,-1); 
				print "\n";
			}
		}
		if ($motorway) { 
			if (!$routeprm[9] or !$routeprm[10]){
				print "Error - Motorway allows Pedestrians or Bikes\n";
				dump_id3($roadhp,0,-1); 
				print "\n";
			}
		}
		if ($walkway) { 
			if (!$routeprm[4] or !$routeprm[5] or !$routeprm[6] or !$routeprm[7] or !$routeprm[8] or !$routeprm[11]){
				print "Error - Walkway allows Vehicles\n";
				dump_id3($roadhp,0,-1); 
				print "\n";
			}
		}
	}	
}


sub rbout_level_check {
	my @nods;
	my @routeprm;
	my $rbclass;
	my @nodid;
	my $hiclass;
	my $hiroad;
	my @hinode;
	my $nidx;
	my $xc;
	my $yc;

	print "Check roundabouts are high enough level...\n";
	for my $roadhp (@roadsh) {	# go through all roads - put node ids into %bynodid
		@nods = @{$roadhp->{nodarray}};
		for (@nods) {
			@nodid = @{$_};
			if($debug{'rblvlchk'}>3){
				print "@{$_}\n"
			}
			if ( defined ${$_}[1] ) {
				if ( defined ${$_}[0]) {
					$nidx = ${$_}[0];
					$xc = $roadhp->{x}[$nidx];
					$yc = $roadhp->{y}[$nidx];
				} else { 
					print "node id not defined!";
				}
				if ( $bynodid{${$_}[1]}{rds}){
					if($debug{'rblvlchk'}>2){
						print "Adding road id $roadhp->{roadid} - ($roadhp->{label}[0]) to node ${$_}[1]\n";
					}
					push @{$bynodid{${$_}[1]}{rds}},$roadhp;
				} else {
					$bynodid{${$_}[1]}{rds} = [$roadhp];
					$bynodid{${$_}[1]}{x} = $xc;
					$bynodid{${$_}[1]}{y} = $yc;
					$bynodid{${$_}[1]}{bdr} = ${$_}[2];
				}
			}
		}
	}

	if($debug{'rblvlchk'}>1){
		my $node = 167667;
		print "Roads connected to node ",$node,":\n";
		print "at ",$bynodid{$node}{y},",",$bynodid{$node}{x},"\n";
#		print Dumper $bynodid{1926};
		for (@{$bynodid{$node}{rds}}){
			print "${$_}{label}[0]\n";
		}
	}

	for my $roadhp (@roadsh) {	# go back through roads
		if(oct($roadhp->{type})==0xc){	# this time only look at roundabouts
			@routeprm = split /,/,$roadhp->{routeparam};
			$rbclass = $routeprm[1];
			$hiclass = $rbclass;
			undef $hiroad;
			undef @hinode;
			if($debug{'rblvlchk'}>1){
				print "checking road id $roadhp->{roadid} - class $rbclass\n"
			}
			@nods = @{$roadhp->{nodarray}};
			for (@nods) {			# for each node
				@nodid = @{$_};
				if ( defined ${$_}[1]){
					for (@{$bynodid{${$_}[1]}{rds}}){
						my $road2 = $_;
						if ( defined $road2->{routeparam} ) {
							@routeprm = split /,/,$road2->{routeparam};
							if ( $routeprm[1] > $hiclass ){
								$hiclass = $routeprm[1];
								@hinode = @nodid;
								$hiroad = $road2;
							}
						}
					}
				}
			}
			if ($rbclass < 1){
				print "roundabout id $roadhp->{roadid} class $rbclass is too low at $nodid[3],$nodid[4]\n";
			} else {
				if (@hinode){
					print "road id $hiroad->{roadid} - class $hiclass is higher class than roundabout id $roadhp->{roadid} class $rbclass at $hinode[3],$hinode[4]\n";
				}
			}
		}
	}
}


sub lnid_check {
	my %rdids;
	my %usedrnids;
	
	print "Check LinzNumbIDs are valid...\n";
	for my $linzid (keys %bylinznumbid){
		if ($debug{'lnidcheck'}>0) {print "linzid is $linzid\n"}
		if ($debug{'lnidcheck'}>1){
			print Dumper($bylinznumbid{$linzid});
			print Dumper($bylinzid{$linzid});
		}
		for my $rdptr (@{$bylinzid{$linzid}}){
			if ($debug{'lnidcheck'}>0) {print "\troad [$rdptr->[0]], defined in linzid$rdptr->[1]\n"}
			$rdids{$rdptr->[0]} = 1;
		}
		for my $lnid (keys %{$bylinznumbid{$linzid}}){
			if ($debug{'lnidcheck'}>0) {print "\tlinznumbid is $lnid\n"}
			if ($usedrnids{$lnid}){
				if ( $usedrnids{$lnid}->[0] != $linzid ){
					print "Error! Linznumbid $lnid associated with two different Linzids\n";
					print "Linzid $linzid : ";
					dump_id3($roadsh[$bylinznumbid{$linzid}{$lnid}[0][0]],0,-1);
					print "Linzid $usedrnids{$lnid}->[0] : ";
					dump_id3($roadsh[$usedrnids{$lnid}->[1]],0,-1);
				}
			} else {
				$usedrnids{$lnid} = [$linzid,$bylinznumbid{$linzid}{$lnid}[0][0]];
			}
			for my $rdptr (@{$bylinznumbid{$linzid}{$lnid}}){
				if ($debug{'lnidcheck'}>0) {print "\t\troad [$rdptr->[0]], defined in linzid$rdptr->[1]\n"}
				if ($rdids{$rdptr->[0]}){
					delete $rdids{$rdptr->[0]}
				} else {
					print "Strange error: road [$rdptr->[0]], linzid$rdptr->[1], has linznumbid $lnid but wasn't set in bylinzid\n";
					dump_id3($roadsh[$rdptr->[0]],0,-1);
				}
			}
		}
		if($debug{'lnidcheck'}>1){
			print "rdids is:\n";
			print Dumper(%rdids);
		}
		if (keys %rdids){
			print "Warning: linzid $linzid has sections with linznumbids defined. The following road ids have no linznumbid\n";
			for my $key (keys %rdids) {
				dump_id3($roadsh[$key],0,-1);
			}
			undef %rdids;
		}
	}
	if($debug{'lnidcheck'}>0){
		print "Used rnids:\n";
		for my $rnid(sort keys %usedrnids){
			print "linznumbid: $rnid, linzid: ${usedrnids{$rnid}->[0]}, road[${usedrnids{$rnid}->[1]}]\n";
		}
	}
}

sub read_file {
	my $nndesc = shift;
	my $postfix = shift;
	my $variable = shift;
	my $extras = shift;
	my $nnfile;
	my $fn;
	my $allline;
	my $cnt;
	my $idval;
	my $latlon;
	my $xval;
	my $yval;
	my $zval;
	my $label;
	my $maxdiff = 0.0001;
	my @chunks;

	$fn = File::Spec->join($basedir,'LinzDataService','NodeNets',"${basefile}_${postfix}.txt");

	if ( !open $nnfile, '<', $fn ){
		print STDERR "$nndesc file $fn not found\n";
		return;
	}

	print "reading $nndesc from $fn\n";
	while (<$nnfile>){
		chomp;
		$allline = $_;

		next if /^#.*/; #comment line
		@chunks = split/\t/;

		$idval = shift @chunks;
		next if not defined $idval; #blank line?
		if ($idval !~ /^\d+$/){
			print "Error - in $nndesc file, line $. - node id is not numeric\n";
			next;
		}
		if (defined ($variable->{$idval})) {
			print "Warning - in $nndesc file - Multiple definitions for id $idval on lines $variable->{$idval}{lnum} and $.\n";
			next;
		}
		if (!defined($bynodid{$idval})) {
			print "Error - in $nndesc file, line $. - node ID $idval not found in $basefile.mp\n";
			next;
		}

		$latlon = shift @chunks;
		$cnt++;

		($yval,$xval,$zval) = split/ /,$latlon;
		if (not defined $yval ){
			print "Error - in $nndesc file, line $. - no latitude given for ID $idval\n";
			next;
		}
		if ($yval !~ /^-\d{2}\.\d{4,}$/){
			print "Error - in $nndesc file, line $. - strange latitude $yval\n";
			next;
		}
		if (abs($yval-$bynodid{$idval}{x})>$maxdiff) {
			print "Error - in $nndesc file - latitude of id $idval on line $. ($yval) is too different to $bynodid{$idval}{x}\n";
			next;
		}
		$variable->{$idval}{y}=$yval;

		if (not defined $xval ){
			print "Error - in $nndesc file, line $. - no longitude given for ID $idval\n";
			next;
		}
		if ($xval !~ /^\d{3}\.\d{4,}$/){
			print "Error - in $nndesc file, line $. - strange longitude $xval\n";
			next;
		}
		if (abs($xval-$bynodid{$idval}{y})>$maxdiff) {
			print "Error - in $nndesc file - longitude of id $idval on line $. ($xval) is too different to $bynodid{$idval}{y}\n";
			next;
		}
		$variable->{$idval}{x}=$xval;
		if ($zval){
			print "Error - in $nndesc file, line $. - extra text after longitude: $zval (space instead of tab?)\n";
			next;
		}

		$label = shift @chunks || "";
		$variable->{$idval}{label} = $label;

		if ($extras){
			for my $extra (@$extras){
				$variable->{$idval}{$extra} = shift @chunks;
			}
		}

		$variable->{$idval}{lnum}=$.;
		$variable->{$idval}{line}=$allline;
	}
	close $nnfile;
	print "$cnt nodes read\n";
	if ($debug{'readfile'}) {print Dumper %$variable}
}

sub read_node_net_names {
	read_file('node network name','NetNames',\%nodenets);
}

sub read_core_nodes {
	read_file('core nodes','CoreNodes',\%corenodes,["oneway"]);
}

sub read_no_way_back {
	read_file('no way back nodes','NoWayBack',\%nowayback);
}

sub read_no_expected_route {
	read_file('no expected route nodes','NoExpectedRoute',\%noexpectedroute);
}


sub numbered_id0 {
#	my $i;
	my $thisrd;
	my $type;
	my $dec;
	my $numptr;
	my $isnum;
	
	print "Check for numbering on Linzid=0 roads...\n";
	if ( exists(${$byid}{0})){ #of course it does, but...
		my @id0 = @{${$byid}{0}};
		for my $i (@id0){
			$isnum = -1;
			$thisrd = $roadsh[$i->[0]];
			$type = $thisrd->{type};
			$dec = oct($type);
			if ($debug{'numberedid0'}){print "numbered_id0 - type is $dec\n";}
			if ( $dec <= oct("0xC") or $dec == oct("0x16")) {	#<+roundabout
				$numptr = $thisrd->{numptr};
				if ( $numptr ) {
					for (@{$numptr}) {
					if ($debug{'numberedid0'}){print "numbered_id0 - ${$_}[1],${$_}[4] \n";}
						if (${$_}[1] ne "N" or ${$_}[4] ne "N"){ $isnum = ${$_}[0] }
						if ($isnum >= 0){
							print "Type is $type/$roadtype{$dec}, ";
							dump_id3($thisrd,$isnum,-1);
						}
					}
				}
			}
		}
	} else {
		print "None found\n";
	}
}

sub levels_check{

	my %roads_for_level_3 = (
		0x01 => 1, #major highway
		0x02 => 1, #principal highway
		0x1e => 1, #international border
	);

	my %polys_for_level_3 = (
		0x28 => 1, #sea/Ocean
		0x3c => 1, #large lake
		0x3d => 1, #large lake
		0x42 => 1, #major lake
		0x43 => 1, #major lake
		0x44 => 1, #large lake
		0x46 => 1, #major lake
	);

	print "check for roads of type=0 or too low a level...\n";
	for my $roadhp (@roadsh) {
		my $rdn = defined $roadhp->{label}[0] ? $roadhp->{label}[0] : "(blank)";
		my $level = $roadhp->{endlevel};
		my $type = $roadhp->{type};
		if (oct($type) == 0 ) {
			my $errmsg = "Road has type = 0";
			print $errmsg,":\t";
			dump_id3($roadhp,0,-1);

		}
		if ($level < 1) {
			my $errmsg =  "Road on level 0 only";
			print $errmsg,":\t";
			dump_id3($roadhp,0,-1);
		} else {
			if ( $roads_for_level_3{$type} && $level < 3 ){
				my $errmsg = "Road on level$level only";
				print $errmsg,":\t";
				dump_id3($roadhp,0,-1);
			}
		}
	}

	print "check for polygons on too low a level...\n";
	for my $polyhp (@polygons) {
		my $level = $polyhp->{endlevel};
		my $ptype = hex($polyhp->{type});
		my $ptypename = $polytype{$ptype} || $polytype{0};
		my $pname = $polyhp->{label}[0] || "unnamed";
		if ($level < 1) {
			print "Polygon on level 0 only:\t";
			dump_poly2($polyhp,0,-1);
		} else {
			if ( $polys_for_level_3{$ptype} && $level < 3 ){
				print "Polygon on level$level only:\t";
				dump_poly2($polyhp,0,-1);
			}
		}
	}	
}

sub node_tree {
	my $node0 = shift;
	my $lblnode = shift;
	my $nodlstp = shift;

#	print "start at node $node0\n";
	$bynodid{$node0}{done}=1;
	push @$nodlstp, $node0;
	$nodsdone++;
	if ($bynodid{$node0}{bdr}){
		$isborder = $node0;
	}
	if ($nodenets{$node0}{label}){
#		print "Node $node0 is $nodenets{$node0}{line} lblnode is *$lblnode*\n";
		if (! $lblnode){
			$lblnode = $node0;
#			print "set lblnode to $lblnode\n";
		}
	};
	for my $connroad (@{$bynodid{$node0}{rds}}) {
#		print "connroad is: ", Dumper $connroad;
#		print "road: $$connroad{roadid} $$connroad{label}[0]\n";
		my @nods = $$connroad{nodarray};
#		print Dumper @nods;
		for my $rdnode (@nods){
			for my $rdnode2 (@{$rdnode}){
#				print "node $$rdnode2[1]\n";
				if (!defined $bynodid{$$rdnode2[1]}{done}){
#					print "traverse $$rdnode2[1]\n";
					$lblnode = node_tree($$rdnode2[1],$lblnode,$nodlstp);
				}
			}
		}
	}
	return $lblnode;
}

sub restrictionsbynode {
	my @thisrest;
	
	for my $arestrict ( @restrictions ){
		push @{$restrictbynod{$arestrict->{nod}}},$arestrict;
	}
#	print "bynode 164166: ",Dumper %restrictbynod{164166};
}

sub rotoff { # create a 'rotating' increasing offset 
	my $n = shift;
	return ($n % 2)*(2-($n % 4))*int(($n+3)/4);
}

sub createGPX {
	my $gpxhdr = << 'END';
<?xml version="1.0" encoding="UTF-8"?>
<gpx version="1.1" creator="nzogps node_net.pl" xmlns="http://www.topografix.com/GPX/1/1" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xsi:schemaLocation="http://www.topografix.com/GPX/1/1 http://www.topografix.com/GPX/1/1/gpx.xsd">
END
	print STDERR "create GPX file\n";
	my $fn = "${basefile}_routing.gpx";

	if ( !open $gpxfile, '>', $fn ){
		print STDERR "couldn't create file $fn\n";
		return;
	}
	print $gpxfile $gpxhdr;
	for my $wp (keys %corenodes){
		my $x = $bynodid{$wp}{x};
		my $y = $bynodid{$wp}{y};
		my $l = $corenodes{$wp}{label};
		print $gpxfile "<wpt lat=\"$x\" lon=\"$y\">\n\t<name>CorePt-$l</name>\n</wpt>\n";
	}
}



sub emitGPXtrk {
	my $np = shift;
	my $rp = shift;
	my $llshift = 0.00005;

	if (!$gpxfile){
		createGPX();
	}
	$colourcnt = ($colourcnt + 1) % 16;	#cycle through available Garmin colours
	my $x0 = rotoff($colourcnt);		# add an offset to tracks to make each one clearer
	my $y0 = rotoff($colourcnt+1);
	if($debug{'emit_GPXtrk'}) {print "GPX:  np: $#$np rp:\t$#$rp\n"}

	print $gpxfile "<trk><name>$np->[0]-$np->[-1]</name>\n";
	print $gpxfile "\t<desc>";
	for my $cnt (0..$#$np){
		my $rl = $rp->[$cnt]{label}[0] || 'UnDeF';
		my $rr = $rp->[$cnt]{roadid} || 'UnDeF';
		my $summary = "$np->[$cnt]\t$rr\t$rl";
		print $gpxfile " $summary";
		if($debug{'emit_GPXtrk'}) {print "gpxt: $cnt $summary \n"}
	}
	print $gpxfile "\t</desc>\n";
	print $gpxfile '	<extensions><gpxx:TrackExtension xmlns:gpxx="http://www.garmin.com/xmlschemas/GpxExtensions/v3">';
	print $gpxfile "\t<gpxx:DisplayColor>$colours[$colourcnt]</gpxx:DisplayColor></gpxx:TrackExtension></extensions>\n";
	print $gpxfile "\t<trkseg>\n";
	for my $cnt (0..$#$np){
		my $rnode = $np->[$cnt];
		my $x = $bynodid{$rnode}{x}+$x0*$llshift;
		my $y = $bynodid{$rnode}{y}+$y0*$llshift;
		my $rdpti1;
		my $rdpti2;
		print $gpxfile "\t\t<trkpt lat=\"$x\" lon=\"$y\"></trkpt>\n";
		my $na = $rp->[$cnt]{nodarray};
		if ( $cnt < $#$np){
			for my $i (0..$#$na){
				# print "looking for $rnode and $np->[$cnt+1] - i: $1 na->[i][1] : $na->[$i][1] na->[i][0] : $na->[$i][0]\n";
				if ($na->[$i][1] == $rnode) {$rdpti1 = $na->[$i][0]};
				if ($na->[$i][1] == $np->[$cnt+1]) {$rdpti2 = $na->[$i][0]};
			}
		}
#		print "rnode: $rnode nnode: ",defined $np->[$cnt+1] ? $np->[$cnt+1] :'undef'," rdid: $rp->[$cnt]{roadid} rdpti1: ", defined $rdpti1 ? $rdpti1 : 'undef',"  rdpti2: ",defined $rdpti2 ? $rdpti2 : 'undef',"\n";
		if ( defined $rdpti1 && defined $rdpti2 ){
			if ( $rdpti1 < $rdpti2 ){
				for my $i ($rdpti1+1..$rdpti2-1){
					my $x = $rp->[$cnt]{x}[$i]+$x0*$llshift;
					my $y = $rp->[$cnt]{y}[$i]+$y0*$llshift;
					print $gpxfile "\t\t<trkpt lat=\"$x\" lon=\"$y\"></trkpt>\n";
#					print  "Forward road trkpt $i lat=\"$x\" lon=\"$y\"\n";
				}
			} else {
				print "reverse - rdpti1 $rdpti1 rdpti2 $rdpti2 \n";
				for my $i (reverse $rdpti2+1..$rdpti1-1){
					# print STDERR "reverse i=$i\n";
					my $x = $rp->[$cnt]{x}[$i]+$x0*$llshift;
					my $y = $rp->[$cnt]{y}[$i]+$y0*$llshift;
					print $gpxfile "\t\t<trkpt lat=\"$x\" lon=\"$y\"></trkpt>\n";
#					print "Reverse road trkpt $i lat=\"$x\" lon=\"$y\"\n";
				}
			}
		}
		if($debug{'emit_GPXtrk'}) {
			print "emitGPXtrk: nodarray:\n";
			dump_nodarray($rp->[$cnt]{nodarray});
		}
	}
	print $gpxfile "\t</trkseg>\n";
	print $gpxfile "</trk>\n";
}

sub traverseroute {
	my $vp = shift; # visited points pointer
	my $np = shift; # node list pointer
	my $rp = shift; # road list pointer
	my $nod = shift;
	my $fnod = shift; #if fnod is negative, find any connection to core
	my $prevnod = shift; # need previous for restrictions
	my $prevrd = shift;
	my @reta;
	my $rdcnt = 0;
	my $nodidx;
	my $rddir;

	my $debugthis = $debug{'traverse_route'} && ( $debug{'traverse_route'} == 1 || grep {/$debug{'traverse_route'}/} ($np->[0],$fnod)); #this is probably wrongas $nod varies
	if ($debugthis){ 
		my $bnrsz = scalar(@{$bynodid{$nod}{rds}});
		print "tr - nod: $nod fnod: $fnod bynodid{nod) has $bnrsz entries\n";
	}
	$vp->{$nod}=1;
	for my $connroad (@{$bynodid{$nod}{rds}}) {
		$rddir=0;
		my %nodindex;
		my $rdlbl = $$connroad{label}[0] || '';
		my $rdid = $$connroad{roadid} || 'UnDef';
		if ($debugthis) { print "tr - nod: $nod fnod: $fnod rdid: $rdid rdlbl: $rdlbl\n"; }
		if ($debugthis) { print "tr - nod: $nod fnod: $fnod routeprm: ", Dumper $connroad->{routeparam}; }
		if ($connroad->{routeparam}){
			my @routeprm = split /,/,$connroad->{routeparam};
			$rddir = $routeprm[2];
		}

		$rdcnt++;
#		print Dumper $connroad;
		if ($debugthis) { print "road $rdcnt : $connroad->{roadid} $rdlbl\n" }
		my @nods = $connroad->{nodarray};
		push @$rp,$connroad;

		# print STDERR Dumper @nods[0];
		my $nods0 = $nods[0];
		for my $i (0..$#$nods0){
			my $nd = $nods0->[$i];
			#for my $j(0..$#$nd){
			#print STDERR "i $i j $j  $nd->[$j] \n";
				$nodindex{$nd->[1]}=$i;
		}


		for my $rdnode (@nods){

			my @nodes2go;	# nodes that are options to route to?
			for my $i (0..$#$rdnode){
				my $rdnode2 = $rdnode->[$i];
				if ($debugthis) { print "checking 0-$#$rdnode - node is $rdnode2->[1]\n"; }
				if ( $rdnode2->[1] == $nod ){
					if ($debugthis) { print "nodidx is $i\n"; }
					$nodidx = $i;
					last;
				}
			}
			if ($debugthis) { 
				print "nodindex: \n";
				for my $k (keys %nodindex){
					print "\t$k\t$nodindex{$k}\n";
				}
			}
			if ( $nodidx != $#$rdnode ){ 
				if ($debugthis) { print "add $nodidx..$#$rdnode to nodes2go\n";}
				@nodes2go = ( $nodidx..$#$rdnode);
				if ($debugthis) { print "nodes2go now @nodes2go\n"}
			}
			if ( $nodidx > 0 && !$rddir ){ # not a one-way road, and >0 meaning there are nodes available in reverse direction
				my $max = $nodidx-1;
				if ($debugthis) { print "rev! add 0..$max to nodes2go\n";}
				push @nodes2go, (0..$max);
			} else {
				if ($debugthis) { print "No back travel. rdid=$$connroad{roadid} node $nod nodidx=$nodidx rdnodecnt=$#$rdnode rddir=$rddir\n";}
			}
			if ($restrictbynod{$nod}){
		#		print STDERR "node $nod has restrictions\n", Dumper $restrictbynod{$nod};
				for my $restrictp (@{$restrictbynod{$nod}}){
					if ($debugthis) { print "nod $nod restr rd0: $restrictp->{trafrds}[0] prev rd: $prevrd restr rd0: $restrictp->{trafrds}[1] connrd: $connroad->{roadid}\n"}
					if (defined $prevrd){
						if (( $restrictp->{trafrds}[0] == $prevrd ) &&
							( $restrictp->{trafrds}[1] == $connroad->{roadid} ) &&
							( $restrictp->{trafpts}[0] == $prevnod )) {
								# need to delete all in this direction
								# but what about reverse direction?
								# do we need to delete this node from visited to allow subsequent?
							my $restridx = $nodindex{$restrictp->{trafpts}[2]};
							if ( $restridx ){
								if ($debugthis) { print "rtp2 is $restrictp->{trafpts}[2] restrid is $restridx\n" }
								my $end;
								my $send;
								if (@nodes2go){
									if ($restridx > $nodidx){
										while ($nodes2go[-1] >= $restridx ){
											$end = pop @nodes2go;
											if ($debugthis) {print "remove last node $end - $rdnode->[$end][1] from nodes2go\n"}
										}
									} else {
										if ($debugthis) { print "restricting @nodes2go\n"; }
										if ($restridx < $nodidx){
											while ($nodes2go[0] && ($nodes2go[0] <= $restridx)){
												$end = shift @nodes2go;
												if ($debugthis) {print "remove first node $end - $rdnode->[$end][1] from nodes2go\n"}
											}
										} else {
											print "ERROR? should not have equal\n";
										}
									}
								}
								if ($debugthis) {
									print "restricted node $restrictp->{trafpts}[2] is index $restridx\n";
									print "deleting $restrictp->{trafpts}[2] from @nodes2go at node $nod\nrest n2g ";
									for my $n (@nodes2go){
										print "n: $n nd: $rdnode->[$n][1] ";
									}
									print "\n";
								}
							#	@nodes2go = grep {$rdnode->[$_][1] ne $restrictp->{trafpts}[2] } @nodes2go;
							#	undef $vp->{$nod};
								
								if ($debugthis) {
									print "rest n2g ";
									for my $n (@nodes2go){
										print "n: $n nd: $rdnode->[$n][1] ";
									}
									print "\n";
								}
							} else {
								print "node $nod restr rd0: $restrictp->{trafrds}[0] prev rd: $prevrd restr rd0: $restrictp->{trafrds}[1] connrd: $connroad->{roadid}\n";
								print "restridx for $restrictp->{trafpts}[2] not found\n";
								# print "nodes are:\n";
								# print Dumper @nods;
								# print Dumper %nodindex;
								# for my $rdnode (@nods){
									# print  $$rdnode[0][1],"\n";
								# }
							}
						}
					} else {
						# my $mess = Carp::longmess();
# #						print STDERR "prevrd not defined - nod $nod rptr0: $restrictp->{trafrds}[0] rptr1:  $restrictp->{trafrds}[1] crd: $connroad->{roadid}\n$mess\n";
						# print "prevrd not defined - nod $nod rptr0: $restrictp->{trafrds}[0] rptr1:  $restrictp->{trafrds}[1] crd: $connroad->{roadid}\n\n$mess\n";
						# print "np: ",Dumper $np;
						# for my $i (0..$#$np){
							# my $rdlbl = $rp->[$i]{label}[0] || '';
							# print "$i - $$np[$i] - $rp->[$i]{roadid} $rdlbl\n";
						#}
					}
				}
			}
			if ($debugthis) { print "nodes2go is @nodes2go\n";}
			for my $i (@nodes2go){
				my $rdnode2 = $rdnode->[$i];
				if ($debugthis) { print "n2g: i is $i. rdnode2 is @$rdnode2\n";}
				if ($cmdopts{limit} && $#$np > $cmdopts{limit}) {
					print "hit point limit\n";
					if ( $cmdopts{GPX} && grep {/$cmdopts{'GPX'}/} ($np->[0]),$fnod){
						emitGPXtrk($np,$rp);
					}
					return;
				}

				if ($fnod > 0 ){ # fixed finish node
					if ($rdnode2->[1]==$fnod){ 
						if ($debugthis) {print "found node $rdnode2->[1]\n";}
						push @$np, $$rdnode2[1];
						if ( $cmdopts{GPX} && grep {/$cmdopts{'GPX'}/} ($np->[0]),$fnod){
							emitGPXtrk($np,$rp);
						}
						return ($vp,$np,$rp);
					}
				} else {
					if (defined $corenodes{$rdnode2->[1]}){
						if ($debugthis) {print "found corenode $rdnode2->[1]\n";}
						push @$np, $$rdnode2[1];
						if ( $cmdopts{GPX} && grep {/$cmdopts{'GPX'}/} ($np->[0]),$fnod){
							emitGPXtrk($np,$rp);
						}
						return ($vp,$np,$rp);
					}
				}
				if (!defined $vp->{$rdnode2->[1]}){
					push @$np, $rdnode2->[1];
					if ($debugthis) { print "traverse $$rdnode2[1]\n";}
####				### here it is ###
					@reta = traverseroute($vp,$np,$rp,$$rdnode2[1],$fnod,$nod,$connroad->{roadid});
					if ( defined $reta[1]) {
#						print "return reta: ",Dumper \@reta;
						return @reta;
					}
					pop @$np;
				}	else {
					if ($debugthis) { print "tr: vp{$$rdnode2[1]} is set no travrt\n";}
				}
			}
			# end of rdnodes
		}
		# output GPX here
		# I don't understand why $np->[0] is sometimes undefined!!! 
		# bcoz it was called from findroute that hadn't initialised np with a node
		#
		if ($debugthis) { print "tr - nod: $nod fnod: $fnod  rdid: $rdid rdlbl: $rdlbl - loop end\n"; }
		if ( $cmdopts{GPX} && grep {/$cmdopts{'GPX'}/} ($np->[0]),$fnod){
			emitGPXtrk($np,$rp);
		}
		pop @$rp;
	}
}

sub findcoreroute{
	my $node1 = shift;
	my %visited;
	my @nodes;
	my @roads;
	my $cnode;


	if (!defined $bynodid{$node1}){
		print "node $node1 not found\n";
		return;
	}

	if (! %corenodes ){
		print "no core nodes\n";
		return;
	}

	if ($corenodes{$node1}){
		print "node $node1 is a core node\n";
		return $node1;
	}
	
	if ( $cmdopts{GPX} && grep {/$cmdopts{'GPX'}/} $node1 ){
		if (!$gpxfile) {
			createGPX();
		}
		my $x = $bynodid{$node1}{x};
		my $y = $bynodid{$node1}{y};
		print $gpxfile "<wpt lat=\"$x\" lon=\"$y\">\n\t<name>Target: $node1</name>\n</wpt>\n";
	}

	(my $vp,my $np,my$rp)=traverseroute({},[$node1],[],$node1,-1);
	if ($vp){ 
		#print "vp: ",Dumper $vp;
		$cnode = $np->[-1];
		print "Route found between $node1 and $cnode:\n";
		# for my $nd (@$np){
			# print "$nd ";
			# $cnode = $nd;
		# }
		# print "\n";

#		for my $i (0..$#$rp){
#			my $label = $rp->[$i]{label}[0] || '';
#			print "rd $i: $label\n";
#		}
	} else {
		if ($noexpectedroute{$node1}){
			$noexpectedroute{$node1}{found}=1;
		} else {
			print "Route not found between $node1 and core nodes\n";
			$nocore{$node1}={
				from => 'core',
				x => $bynodid{$node1}{x},
				y => $bynodid{$node1}{y}
			}
		}
	};
	return $cnode;
}


sub findroute{
	my $node1 = shift;
	my $node2 = shift;
	my $options = shift;
	my %visited;
	my @nodes;
	my @roads;

	if (!defined $bynodid{$node1}){
		print "node $node1 not found\n";
		return 0;
	}

	if (!defined $bynodid{$node2}){
		print "node $node2 not found\n";
		return 0;
	}

	if ($options->{back}){
		if ($corenodes{$node2}){
			print "node 2 - $node2 is a core node\n";
			return 1;
		}
		if ( $cmdopts{GPX} && grep {/$cmdopts{'GPX'}/} $node2 && !$gpxfile){
			createGPX();
	}

	} else {
		if ($corenodes{$node1}){
			print "node 1 - $node1 is a core node\n";
			return 1;
		}
		if ( $cmdopts{GPX} && grep {/$cmdopts{'GPX'}/} $node2 && !$gpxfile){
			createGPX();
		}
	}

	(my $vp,my $np,my$rp)=traverseroute({},[$node1],[],$node1,$node2);
	if ($vp){ 
		#print "vp: ",Dumper $vp;
		print "\nRoute between $node1 and $node2:\n";
#		for my $nd (@$np){
#			print "$nd ";
#		}
#		print "\n";
#		for my $i (0..$#$rp){
#			my $label = $rp->[$i]{label}[0] || '';
#			print "rd $i: $label\n";
			
#		}
		return 1;
	} else {
		print "Route not found between $node1 and $node2\n" if not $options->{silent};
		if ($options->{back}){
			if ( $noexpectedroute{$node2}){
				print "But node $node2 is in can't route back file\n";
				$noexpectedroute{$node2}{found}=1;
			} else {
				if (!$corenodes{$node2}){
					$noreturn{$node2}={
						from => $node1,
						x => $bynodid{$node2}{x},
						y => $bynodid{$node2}{y}
					}
				}
			}
		} else {
			if (!$corenodes{$node1}){
				$noreturn{$node1}={
					from => $node2,
					x => $bynodid{$node1}{x},
					y => $bynodid{$node1}{y}
				}
			}
		}
		return 0;
	};
}


sub findallroutes {
	my $cnt;
	my $timest;
	my $timend;
	my $elapsed;
	my $tstr;
	my $corenode;
	my $csvf;
	my $firstrow = 1;
	my $slowthresh = 0.35;

	if ( $cmdopts{slowthresh} ){
		$slowthresh = $cmdopts{slowthresh};
		print STDERR "slow threshold = $slowthresh\n";
	}

	$timest = localtime;
	$tstr = $timest->datetime;
	print "Start time: $tstr\n";

	for my $row (
		sort {
			$b->[1] <=> $a->[1] ||
			$b->[2] <=> $a->[2] ||
			$b->[4] cmp $a->[4]
		} @noddata )
	{

		my $chunklabelnode;
		my $clabel = $nodenets{$row->[3]}{label} || '';

		if ($firstrow && $cmdopts{nobigchunk}) {	# Dont process largest chunk. Use this for testing logic related to smaller chunks
			$firstrow = 0;
			next;
		}

		last if $row->[1] == 2; # no point in doing 2 point nets

		print STDERR "Net: $row->[3] size $row->[1]\n";
		print		"Net: $row->[3] size $row->[1]\n";

#		print Dumper $row;

		if ( ! grep { exists $corenodes{$_}} @{$row->[4]}){
			print STDERR "no core nodes found in this net\n";
			print "no core nodes found in this net\n";
			if ($row->[3]){
				print "Use net label node $row->[3] $clabel for routing\n";
				print STDERR "Use net label node $row->[3] $clabel for routing\n";
				$chunklabelnode = $row->[3];
			}
		}

		for my $nod(@{$row->[4]}){
			$cnt++;
			print STDERR "$cnt find route between $nod and core nodes\n";
			print "$cnt find route between $nod and core nodes\n";
			my $start_time = [gettimeofday];
			if ($chunklabelnode){	# no core nodes in this chunk, but has a label node we can try routing to/from
				findroute($nod,$chunklabelnode);
				findroute($chunklabelnode,$nod);
			} else {
				$corenode = findcoreroute($nod); ################ MAIN CALL #########################
				if ( $corenode ) {
					my $coretries = 0;
					if ($corenodes{$corenode}{oneway}){
						print "core node is oneway\n";
						my $retnode;
						print STDERR "found route from $nod to to oneway node $corenode\n";
						print "found route from $nod to to oneway node $corenode\n";
						if ( $nowayback{$nod}){
							print "node $nod is marked as no way back\n";
							if (findroute($corenode,$nod,{silent=>1,back=>1})){
								print "Error! Route back found from node $corenode to node $nod but should not as $corenode is marked as one way\n";
							}
						} else {
							print "node $nod is returnable\n";
							for my $cnode (keys %corenodes){
								next if $corenodes{$cnode}{oneway};
								$coretries++;
								print "find oneway back. Try $coretries from $cnode to $nod\n";
								$retnode = findroute($cnode,$nod,{silent=>1,back=>1});
								last if $retnode;
							}
							if ( !$retnode ){
								print "Route not found between any core node and $nod\n";
							}
						}
						print "Tried $coretries core nodes to find route to $nod\n";
					} else {
						print "corenode $corenode is twoway. Find route back from $corenode to node $nod \n";
						if ( $nowayback{$nod}){
							print "node $nod is marked as no way back\n";
							if (findroute($corenode,$nod,{silent=>1,back=>1})){
								print "Error! Route back found from node $corenode to node $nod but should not as $corenode is marked as one way\n";
							}
						} else {
							print "node $nod is returnable\n";
							findroute($corenode,$nod,{back=>1});
						}
					}
				}
			}
			my $elapsed = tv_interval($start_time);
			printf "$cnt: %.4f sec\n",$elapsed;
			if ($elapsed > $slowthresh){
				$slownodes{$nod}={
					time => $elapsed,
					x => $bynodid{$nod}{x},
					y => $bynodid{$nod}{y}
				}
			}
		}
		if ( $cmdopts{GPX} && $gpxfile ){
			print $gpxfile "</gpx>\n";
			close($gpxfile);
		}
	}

	$timend = localtime;
	$tstr = $timend->datetime;
	print "End time: $tstr\n";
	$elapsed = $timend - $timest;
	$tstr = gmtime($elapsed)->hms;
	print "Elapsed time: $tstr\n";

	my $fn = "${basefile}_SlowNodes.csv";
	if ( !open $csvf, '>', $fn ){
		print STDERR "csv file $fn not created\n";
		return;
	}
	for my $key (keys %slownodes){
		print $csvf "$slownodes{$key}->{y},$slownodes{$key}->{x},$key,$slownodes{$key}->{time}\n";
	}
	close $csvf;

	$fn = "${basefile}_noReturn.csv";
	if ( !open $csvf, '>', $fn ){
		print STDERR "csv file $fn not created\n";
		return;

	if (%noreturn){
		for my $key (keys %noreturn){
			print $csvf "$noreturn{$key}->{y},$noreturn{$key}->{x},$key,$noreturn{$key}->{from}\n";
		}
		close $csvf;
	} else {
		print $csvf "";
		}
	}

	$fn = "${basefile}_noCore.csv";
	if ( !open $csvf, '>', $fn ){
		print STDERR "csv file $fn not created\n";
		return;
	}
	if (%nocore){
		for my $key (keys %nocore){
			print $csvf "$nocore{$key}->{y},$nocore{$key}->{x},$key,$nocore{$key}->{from}\n";
		}
		close $csvf;
	} else {
		print $csvf "";
		}
	}

	if (%noexpectedroute){
		for my $key (keys %noexpectedroute){
			if (!$noexpectedroute{$key}{found}){
				my $label = $noexpectedroute{$key}->{label} || "";
				print "Node $key - $label on line $noexpectedroute{$key}->{label} in 'no expected route' file was not found to be unroutable\n";
			}
		}
	}


sub connected_nodes{
	my $stlbl = "StNode";
	my $rdnmlbl = "Road0 name";
	my $netclbl = "Net chunk name";
	my $nodcnt = keys %bynodid;
	my $maxnod = max(keys %bynodid);
	my $maxnodw = max(length($maxnod),length($stlbl));
	my $minnod = min(keys %bynodid);
	my $toprint = 0;

	print "$nodcnt nodes total from $minnod to $maxnod\n";
#	print Dumper %nodenets;

	while ( my @keys_without_values = grep { !defined $bynodid{$_}{done} } keys %bynodid ){
		my @nodlist;
		my $akey = $keys_without_values[0];
#		$akey = 167666;
#		print "$akey $bynodid{$akey}{x},$bynodid{$akey}{y} is not linked\n";
		$nodsdone = 0;
		$isborder = 0;
		my $lblnod = node_tree($akey,'',\@nodlist);
#		print "set w netlbl is $netlbl\n";
#		print "$akey connected to $nodsdone nodes\n";
		push (@noddata,[($akey,$nodsdone,$isborder,$lblnod,\@nodlist)]);
	}
	my $firstrow = 1;
	my %fldlen = (netw => 0, rdname => length($rdnmlbl), chunkname => length($netclbl));

	#calculate field widths
	for my $row ( @noddata ) {
		my $label = '';
		my $clabel = $nodenets{$row->[3]}{label} || '';
		if ( $row->[3] eq '' ) { $toprint++ };
		my $rd0 = @{$bynodid{$row->[0]}{rds}}[0];
		if ( defined %{$rd0}{label}->[0] ){
			$label = %{$rd0}{label}->[0];
			if ( length( $label ) > $fldlen{rdname}) { $fldlen{rdname} = length($label)};
		}
		push (@{$row},$label);
		if ( length( $row->[1] ) > $fldlen{netw}) { $fldlen{netw} = length($row->[1]) };
		if ( length($clabel) > $fldlen{chunkname}) { $fldlen{chunkname} = length($clabel) };
	}

	# print out all/unmatched nets
	for my $row ( 
		sort {
			$b->[1] <=> $a->[1] ||
			$b->[2] <=> $a->[2] ||
			$b->[4] cmp $a->[4]
		} @noddata )
	{
		my $clabel = $nodenets{$row->[3]}{label} || '';
		if ($firstrow && $toprint) {
			$firstrow = 0;
			printf("%*s %*s %*s %*s %*s %*s %*s\n",$maxnodw, $stlbl, $fldlen{netw}, "NetSz", $maxnodw, "Border",9,"StNdX",9,"StNdY",$fldlen{rdname},$rdnmlbl,$fldlen{chunkname},$netclbl);
		}
		if (( $row->[3] eq '' ) || $cmdopts{printall}){
			printf("%*d %*d %*d %.5f %.5f %*s %*s\n",$maxnodw, $row->[0], $fldlen{netw}, $row->[1], $maxnodw, $row->[2],$bynodid{$row->[0]}{x},$bynodid{$row->[0]}{y},$fldlen{rdname},$row->[5],$fldlen{chunkname}, $clabel);
		}
	}
}


sub usage {
	die "Usage: $0 \\path\\mapfile.mp\n\t-p prints all node nets\n\t-s 0.x specifies slow threshold in seconds\n\t-f find routes to and from all nodes
	-b except largest chunk\n\t-g [xxx] create GPX files of tried routes xxx is regex for what gets logged.\n\t-m xx limit length of attempted route to xx nodes";
}


##### Main program starts...

GetOptions(\%cmdopts,'linzid|l','slowthresh|s=f','printall|p','findall|f','nobigchunk|b','GPX|g:s','limit|m=i');

$basedir = File::Spec->curdir();

usage() if (! defined $ARGV[0] || $ARGV[0] eq "");
($basefile, $basedir, $basesuff) = fileparse($ARGV[0],qr/\.[^.]*/);
$basedir = Cwd::realpath($basedir);
if ($basedir =~ m|/$nzogps(.*)$|) {
	if ($1 ne ""){
		$basedir =~ s/$1//;
	}
} else {
	print STDERR "$nzogps not found in path. Unlikely to find numbering files...\n";
}

while (<>){
	
	if (/\[IMG ID\]$/){
		do_header();
		$comment = "";
	} 

	if (/;(.*)/){	#comment
		$comment .= $1."\n";
	}

	if (/^\[Restrict\]$/){
		do_restrict();
		$comment = "";
	}

	if (/^\[POLYGON\]$/ || /^\[RGN80\]$/){
		do_polygon();
		$comment = "";
	}

	if (/^\[POLYLINE\]$/ || /^\[RGN40\]$/){
		do_polyline($comment);
		$comment = "";
	}

	if (/^\[POI\]$/ || /^\[RGN20\]$/){
		do_poi();
		$comment = "";
	}
}

id_check();	# parse comments, set linzid, count autonumber lines, check for errors
routing_check();
sort_by_id();

nolinzidset();
$byid = \%bylinzid;

	rbout_level_check(); #populates %bynodid
	restrictionsbynode();
	read_node_net_names();
	connected_nodes();

	read_core_nodes();
	read_no_way_back();
	read_no_expected_route();
	if ($cmdopts{findall}){
		findallroutes();
	}

	#findroute(162592,167673);
	#findroute(167669,167666);