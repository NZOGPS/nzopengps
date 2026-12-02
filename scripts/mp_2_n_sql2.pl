use strict;
use warnings;
use feature qw "switch say";
use File::Basename;
use Cwd;
use Getopt::Std;
use Data::Dumper;

my $basefile;
my $basedir;
my $basesuff;

my $paperdir = "PaperRoads";
my $linzpaper = "LinzDataService\\$paperdir";
my $nzogps = "nzopengps";
my $maxlbl = 3;
my $comment;
my @roads;
my @polys;
my @pois;
my $polyelms;
my %cities;
my @namesnot2index;
my %bysufi;
my %bylinzid;
my $byid;
my %papernumbers;

my %debug = (
	sbid			=> 0,
	overlaperr		=> 0,
	olcheck			=> 0,
	ol1numtype		=> 0,
	readpapernums	=> 0,
	unnumbered		=> 0,
	addnode			=> 0,
);

my %cmdopts=();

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
);

my %sufiroadname;
my %x;
my %y;

sub do_header {
	my $found = 0;
	while (<>){
		if (/^LblCoding=9/i) {
			$found = 1;
		}
		if (/^\[END-IMG ID\]$/)	{ #end of header
			last;
		}
	}
	print "\nError: LblCoding=9 found in header\n\n" unless $found;
}

sub do_cities {
	# assume a lot, e.g. cn=x, rn = m
	while (1){
		my $ctcty;
		my $cityn = (<>); # CityN=xxx or [END-Cities]
		return if ($cityn =~ /^\[END-Cities\]$/);
		unless ($cityn =~ /^City(\d+)=(.+)/) { die "CityN=xxx not found in Cities: $cityn\n"; }
		my $ctnum = $1;
		my $ctnam = $2;
		my $regn = (<>); # RegionIdxnnn=mm 
		unless ($regn =~ /^RegionIdx(\d+)=(\d+)/) { die "RegionIdxnnn=mm not found in Cities: $regn\n"; } 
		my $ctidx = $1;
		my $ctidn = $2;
		if ( $ctidx != $ctnum ){ die "Odd - $ctidx != $ctnum - $cityn,$regn" }#maybe odd formatting as \ns not stripped
		if ( defined $cities{$ctidx}) {die "city idx $ctidx already defined before $cityn"}
		if ($ctnam =~ /(.*), (.*)/){
			$ctnam = $1;
			$ctcty = $2;
		} else {
			$ctcty = '';
		}
		$cities{$ctidx}=[$ctidn,$ctnam,$ctcty];
	}
}

sub do_polygon {
	my $comment = shift;	#0
	my $type;		#1
	my $label;		#2
	my $endlevel = 0;	#3
	my $cityidx;	#4
	my $coordstr;
	my @coords;
	my @x;	#5
	my @y;	#6
	while (<>){
		if (/^Type=(.*)$/)         { $type = $1 };
		if (/^Label=(.*)$/)        { $label = $1 };
		if (/^EndLevel=(.*)$/)     { $endlevel = $1 };
		if (/^Data(\d+)=(.*)$/)	{ # bit of work here...
			my $level = $1;
			my $coordstr = $2;
			my @xi;
			my @yi;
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
					push @xi,$1;
					push @yi,$2;
				} else {
					print "invalid coord: $_ line $.\n";
				}
			}
			push @x, \@xi;
			push @y, \@yi;
			$polyelms++;
		}
		if (/^\[END\]$/)	{ #end of def - collect everything up and exit
			push @polys,[$comment,$type,$label,$endlevel,$cityidx,\@x,\@y];	
			last;
		}
	}
}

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

sub do_polyline{
	my $comment = shift;	#0
	my $type;		#1
	my @label;		#2
	my $endlevel = 0;	#3
	my $cityidx;	#4
	my $roadid;		#5
	my $routeparam;	#6
	my $lineno = $.;	#7
	my @sufi=(-1,-1,-1);	#8
	my @linzid=(-1,-1,-1);	#18
	my $linznumbid=0;	#19
	my @data;
	my @numbers; #for now?
	my $coordstr;
	my @coords;
	my @x;	#9
	my @y;	#10
	my @nods;	#11
	my $label2;	#12
	my $numnum = 0;	#14
	my $dirindicator;  #16
	my $autonum = -1; #17
	my $sparseok = ""; #20
	my @numarray;
	my @nodarray;

	while (<>){
		if (/^Type=(.*)$/)         { $type = $1 };
		if (/^Label([23]?)=(.*)$/)        { $label[$1?$1-1:0] = $2 };
		if (/^EndLevel=(.*)$/)     { $endlevel = $1 };
		if (/^CityIdx=(.*)$/)      { $cityidx = $1 };
		if (/^RoadID=(.*)$/)       { $roadid = $1 };
		if (/^RouteParam=(.*)$/)   { $routeparam = $1 };
		if (/^Label2=(.*)$/)       { $label2 = $1 };
		if (/^DirIndicator=(.*)$/) { $dirindicator = $1 };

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
				$i=~s/~\[0x[[:xdigit:]]+\]/SH/ if defined($i);
			}
			parsenums(\@numarray,@numbers);
			parsenods(\@nodarray,\@x,\@y,@nods);
			push @roads,[$comment,$type,\@label,$endlevel,$cityidx,$roadid,$routeparam,$lineno,\@sufi,\@x,\@y,\@numarray,\@nods,$label2,$numnum,\@nodarray,$dirindicator,$autonum,\@linzid,$linznumbid,$sparseok];
#			--------------------0---1-------2---------3---------4------5---------6----------7------8--------10---11---------12------13------14--------15-----------16----------17-------18-------19-------20			
			last;
		}
	}
}
	
sub do_poi {
	my $comment = shift;	#0
	my $type;		#1
	my @label;		#2
	my $endlevel = 0;	#3
	my $cityidx;	#4
	my $iscity;		#5
	my $phone;		#6
	my $streetdesc;	#7
	my $lineno = $.;	#8
	my @data;
	my $coordstr;
	my @coords;
	my @x;	#9
	my @y;	#10

	while (<>){
		if (/^Type=(.*)$/)         { $type = $1 };
		if (/^Label([23]?)=(.*)$/) { $label[$1?$1-1:0] = $2 };
		if (/^EndLevel=(.*)$/)     { $endlevel = $1 };
		if (/^CityIdx=(.*)$/)      { $cityidx = $1 };
		if (/^City=(.*)$/)         { $iscity = $1 };
		if (/^Phone=(.*)$/)        { $phone = $1 };
		if (/^StreetDesc=(.*)$/)   { $streetdesc = $1 };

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
			push @pois,[$comment,$type,\@label,$endlevel,$cityidx,$iscity,$phone,$streetdesc,$lineno,\@x,\@y];
#			----------------0------1-------2----------3------4--------5------6------7-----8----9----10---11-------------12--------13--------14----------15--------------16---------------17-----------18-------			
			last;
		}
	}
}


sub dump_id2 {
	my $ridptr = shift;
	my $nodno = shift;
	my $nodn2 = shift;
	if ($debug{'dumpid2'}) { print "dump_id2: $ridptr, $nodno, $nodn2\n" }
	my @road = @$ridptr;
	my @x = @{$road[9]};
	my @y = @{$road[10]};
	my $roadname = $road[2][0];
	my $i;

	if ( $roadname eq ""){
		$roadname = "unnamed";
	}
	for my $i (1..2) {
		if ($road[2][$i]){
			$roadname .= " / " . $road[2][$i];
		}
	} 

	if ( $nodn2 < 0 ){
		print "Road is $roadname, Line $road[7], Coord is\t$x[$nodno],$y[$nodno]\n";
	} else {
		print "Road is $roadname, Line $road[7], Coords are $x[$nodno],$y[$nodno] and\t$x[$nodn2],$y[$nodn2]\n";
	}
}


sub id_check {
	my $cmt;
	my @lines;
	my $autonum;
	my $ancnt;
	my $noancnt;

	# parse comments, and...
	print "Check for valid sufis/linzids...\n";
	for my $road (@roads) {
		$cmt = $$road[0];
		@lines = split/\n/,$cmt;
		$autonum = 0;
		for my $line (@lines){
#			print "comment line is: $line\n";

			if ($line=~/^sufi([23]?)=(\d+)/) {
				my $i = $1?$1-1:0;
				if ($$road[8][$i]==-1){
					$$road[8][$i]=$2;
				} else {
					if ($2==$$road[8][$i]){
						print "Warning: multiple copies of same sufi${1}\n";
					} else {
						print " * Error: multiple sufi${1}s $2,$$road[8][$i]\n";
					}
					dump_id2($road,0,-1);
					print "\n";
				}
			}
			else {
				if ($line=~/sufi=/i) {
					print "Warning: odd sufi definition: $line\n";
					dump_id2($road,0,-1);
					print "\n";
				}
			}

			if ($line=~/^linzid([23]?)=(\d+)/) {
				my $i = $1?$1-1:0;
				if ($$road[18][$i]==-1){
					$$road[18][$i]=$2;
				} else {
					if ($2==$$road[18][$i]){
						print "Warning: multiple copies of same linzid${1}\n";
					} else {
						print " * Error: multiple linzid${1}s $2,$$road[18][$i]\n";
					}
					dump_id2($road,0,-1);
					print "\n";
				}
			}
			else {
				if ($line=~/linzid=/i) {
					print "Warning: odd linzid definition: $line\n";
					dump_id2($road,0,-1);
					print "\n";
				}
			}

			if ($line=~/^linznumbid=(\d+)/) {
				if ($$road[19]==0){
					$$road[19]=$1;
				} else {
					if ($1==$$road[19]){
						print "Warning: multiple copies of same linznumbid${1}\n";
					} else {
						print " * Error: multiple linznumbids $1,$$road[19]\n";
					}
					dump_id2($road,0,-1);
					print "\n";
				}
			}
			else {
				if ($line=~/linznumbid=/i) {
					print "Warning: odd linznumbid definition: $line\n";
					dump_id2($road,0,-1);
					print "\n";
				}
			}

			if ($line=~/Auto-numbered=(\d+)/){
				if ($$road[17]==-1){
					$$road[17]=$1;
					$autonum = 1;
				} else {
					print "Warning: multiple Autonumber lines\n";
					dump_id2($road,0,-1);
				}
			}

			if ($line=~/sparseok/i){
				if ($line=~/^SparseOK=(([LRB]\d+)+)/){ # leave it LRB for now, even though it's ignored later on
					$$road[20]=$1;
				} else {
					print "Warning: Odd SparseOK line:\n";
					dump_id2($road,0,-1);
				}
			}
		}


		if ($$road[18][0]==-1){
			for my $i (2..$maxlbl){
				if ($$road[18][$i-1]!=-1){
					print "Warning: linzid$i is set, but linzid is not\n";
					dump_id2($road,0,-1);
				}
			}
		}

		if ($$road[8][0]==-1){
			for my $i (2..$maxlbl){
				if ($$road[8][$i-1]!=-1){
					print "Warning: sufi$i is set, but sufi is not\n";
					dump_id2($road,0,-1);
				}
			}
		}

		$autonum ? $ancnt++ : $noancnt++;
	}
	print sprintf "%s roads autonumbered, %s roads manually numbered.\n", $ancnt ? $ancnt : "No", $noancnt ? $noancnt : "no";
}

sub sort_by_id {
	#must call id_check first to populate sufi & linzid field
	my $sufi;
	my $linzid;
	my $i = 0;
	
	if ($debug{'sbid'}){print "Sort By ID\n"};
	for my $road (@roads) {
		for my $idn (0..$maxlbl-1){
			$sufi = $$road[8][$idn];
			$linzid = $$road[18][$idn];
			if (($idn == 0) || ($sufi!=-1)){ 
				if (exists($bysufi{$sufi})){
					if ($debug{'sbid'}){print "in sbid - another road for sufi $sufi\n"}
					push(@{$bysufi{$sufi}},[$i,$idn]);
				} else {
					if ($debug{'sbid'}){print "in sbid - new sufi $sufi\n"};
					$bysufi{$sufi}[0]=[$i,$idn];
				}
			}
			if (($idn == 0) || ($linzid!=-1)){ 
				if (exists($bylinzid{$linzid})){
					if ($debug{'sbid'}){print "in sbid - another road for linzid $linzid\n"};
				push(@{$bylinzid{$linzid}},[$i,$idn]);
				} else {
					if ($debug{'sbid'}){print "in sbid - new linzid $linzid\n"};
					$bylinzid{$linzid}[0]=[$i,$idn];
				}
			}
		}
		$i++;
	}
}

sub nolinzidset {
	my $dec;
	
	print "Check for roads with no linzid set:\n";
	if ( exists($bylinzid{-1})){
		my @nolinzid = @{$bylinzid{-1}};
		for my $j (@nolinzid){
			$dec = oct(${$roads[$j->[0]]}[1]);
			if ( $dec <= oct("0xC")) {	#<+roundabout
				if ( ${$roads[$j->[0]]}[2][0] ne "") {
					print "Type is ${$roads[$j->[0]]}[1]/$roadtype{$dec}, ";
					dump_id2($roads[$j->[0]],0,-1);
				}
			}
		}
	} else {
		print "None found\n";
	}
}

sub write_city_sql {
	my @vals;
	my $citynam;
	my $citycty;
	my $tablename = $basefile.'_cities';
	my $ldr = ' ';
	my $sqlfile;

	open($sqlfile, '>', "${tablename}.sql") or die "can't create sql file\n";
	print $sqlfile "DROP TABLE IF EXISTS ${tablename};\n";
	print $sqlfile "CREATE TABLE ${tablename} (\"cityid\"  int PRIMARY KEY,\n";
	print $sqlfile "\"label\" varchar(100),\n";
	print $sqlfile "\"city\" varchar(30),\n";
	print $sqlfile "\"rgnidx\" integer,\n";
	print $sqlfile "\"stbound\" geometry(Polygon,4167));\n";
	print $sqlfile "INSERT INTO ${tablename} ";
	print $sqlfile "(\"cityid\",\"label\",\"city\",\"rgnidx\")";
	print $sqlfile " VALUES \n";
	for my $cityidx (keys %cities){
		@vals = @{$cities{$cityidx}};
		# print "city $cityidx - $vals[0] - $vals[1] - $vals[2]\n";
		$citynam = $vals[1];
		$citynam =~ s/\'/\'\'/g; #double quotes to escape them in sql
		if ($vals[2] ne '') { #manually quote name, or set it to null
			$citycty = "'$vals[2]'"
		} else {
			$citycty ='\'\'';
		}
		print $sqlfile "$ldr($cityidx,'$citynam',$citycty,$vals[0])\n";
		$ldr =',';
	}
	print $sqlfile ";\n";
}
sub write_poly_sql {
	my @x;
	my @y;
	my @xi;
	my @yi;
	my $i;
	my $areaname;
	my $j;
	my $ldr = ' ';
	my $id = 1;
	my $tablename = $basefile.'_polys';
	my $sqlfile;

	open($sqlfile, '>', "${tablename}.sql") or die "can't create sql file\n";
	print $sqlfile "DROP TABLE IF EXISTS ${tablename};\n";
	print $sqlfile "CREATE TABLE ${tablename} (\"polyid\"  int PRIMARY KEY,\n";
	print $sqlfile "\"label\" varchar(100),\n";
	print $sqlfile "\"type\" varchar(10));\n";
	print $sqlfile "SELECT AddGeometryColumn('','${tablename}','the_geom','4167','POLYGON',2);\n";
	print $sqlfile "INSERT INTO ${tablename} ";
	print $sqlfile "(\"polyid\",\"label\",\"type\",the_geom)";
	print $sqlfile " VALUES \n ";
	for my $poly (@polys){
		@x = @{$$poly[5]};
		@y = @{$$poly[6]};

# need to write out non-numbered lines for city index checking?
		if (defined($$poly[2])){
			$areaname = $$poly[2];
			$areaname =~ s/\'/\'\'/g;
		} else {
			$areaname = '';
		}

		print $sqlfile "$ldr($id,'$areaname','$$poly[1]',";
		print $sqlfile "ST_GeomFromText('POLYGON((";
		while (@x){
			@xi = @{pop @x};
			@yi = @{pop @y};
			for ($i=0;$i<=$#xi;$i++){
				print $sqlfile "$yi[$i] $xi[$i],";
			}
			print $sqlfile "$yi[0] $xi[0]"; # close polygon
			if (@x){
				print $sqlfile "),("
			}
		}
		print $sqlfile "))',4167))\n";
		$ldr = ','; #leading char is , after first line
		$id++;
	}
	print $sqlfile ";\n";
}

sub write_line_sql {
	my $debug = 0;
	my @x;
	my @y;
	my @nums;
	my $i;
	my $rdname;
	my $cityidx;
	my $j;
	my $ldr = ' ';
	my $jmax;
	my $first = 1;
	my $tablename = "${basefile}_numberlines";
	my $sqlfile;

	open( $sqlfile, '>', "${tablename}.sql") or die "can't create sql file\n";
	print $sqlfile "DROP TABLE  IF EXISTS ${tablename};\n";
	print $sqlfile "CREATE TABLE ${tablename} (";
	print $sqlfile "gid serial PRIMARY KEY,\n";
	print $sqlfile "roadid integer,\n";
	print $sqlfile "label varchar(100),\n";
	print $sqlfile "type varchar(10),\n";
	print $sqlfile "linzid integer,\n";
	print $sqlfile "linznumbid integer,\n";
	print $sqlfile "cityidx integer,\n";
	print $sqlfile "sparseok varchar(30),\n";
	print $sqlfile "nnum integer,\n";
	print $sqlfile "ltype character(1),\n";
	print $sqlfile "lstart integer,\n";
	print $sqlfile "lend integer,\n";
	print $sqlfile "rtype character(1),\n";
	print $sqlfile "rstart integer,\n";
	print $sqlfile "rend integer,\n";
	print $sqlfile "the_geom geometry(LineString,4167));\n";

	print $sqlfile "INSERT INTO ${tablename} ";
	print $sqlfile "(roadid,label,type,linzid,linznumbid,cityidx,sparseok,nnum,ltype,\"lstart\",\"lend\",\"rtype\",\"rstart\",\"rend\",the_geom)";
	print $sqlfile " VALUES \n";

	for my $road (
		sort {
			($$a[5]    // 999999999 )<=> ($$b[5] // 999999999) ||
			($$a[2][0] // '') cmp ($$b[2][0] // '')
		} @roads ) {

#		$debug = $$road[5] ~~ [388,1586,38790,614,27604]; # comment/uncomment for debugging, numbers are roadids to debug
		next if !defined($$road[5]); #ignore non-routing lines 
		@x = @{$$road[9]};
		@y = @{$$road[10]};
		@nums = @{$$road[11]};
		if (defined ($$road[2][0])){
			$rdname = $$road[2][0];
			$rdname =~ s/\'/\'\'/g;
		} else {
			$rdname = '';
		}
		if (defined $$road[4]) {
			$cityidx = $$road[4];
		} else {
			$cityidx = 0;
		}
		if ($debug){
			print STDERR Dumper $road;
			print STDERR "\$#nums is $#nums\n";
		}
		if ( not @nums){ #road with no numbering
			if ($debug){ print STDERR "setting nums\n"; }
			@nums=['0','N','-1','-1','N','-1','-1',1,'0,N,-1,-1,N,-1,-1'];
		}
		for ($i=0;$i<=$#nums;$i++){
			if ($debug){
				print STDERR "road is $$road[5] i is $i\n";
				print STDERR Dumper @nums;
			}
			print $sqlfile "$ldr('$$road[5]','$rdname','$$road[1]','$$road[18][0]','$$road[19]',$cityidx,'$$road[20]','$i',";
			$ldr = ','; #leading char is , after first line
			for ($j=1;$j<7;$j++){
				print $sqlfile "'$nums[$i][$j]'";
				if ($j<6){
					print $sqlfile ",";
				}
			}
			print $sqlfile ",ST_GeomFromText('LINESTRING(";
			# for geom
			$jmax = $i==$#nums?$#x:$nums[$i+1][0];
			for ($j=$nums[$i][0];$j<=$jmax;$j++){
				print $sqlfile "$y[$j] $x[$j]";
				if ($j<$jmax){
					print $sqlfile ",";
				}
			}
			print $sqlfile ")',4167))\n";
		}
	}
	print $sqlfile ";\n";
}

sub write_poi_sql {
	my @x;
	my @y;
	my @nums;
	my $i;
	my $poiname;
	my $cityidx;
	my $phone;
	my $streetdesc;
	my $iscity;
	my $endlevel;
	my $ldr = ' ';
	my $first = 1;
	my $tablename = "${basefile}_pois";
	my $sqlfile;

	open( $sqlfile, '>', "${tablename}.sql") or die "can't create sql file\n";
	print $sqlfile "DROP TABLE  IF EXISTS ${tablename};\n";
	print $sqlfile "CREATE TABLE ${tablename} (";
	print $sqlfile "\"gid\" serial PRIMARY KEY,\n";
	print $sqlfile "\"label\" varchar(100),\n";
	print $sqlfile "\"type\" varchar(10),\n";
	print $sqlfile "\"iscity\" varchar(10),\n";
	print $sqlfile "\"endlevel\" varchar(10),\n";
	print $sqlfile "\"phone\" varchar(100),\n";
	print $sqlfile "\"streetdesc\" varchar(100),\n";
	print $sqlfile "\"cityidx\" integer,\n";
	print $sqlfile "the_geom geometry(Point,4167));\n";

	print $sqlfile "INSERT INTO ${tablename} ";
	print $sqlfile "(\"label\",\"type\",iscity,endlevel,phone,streetdesc,cityidx,the_geom)";
	print $sqlfile " VALUES \n";

	for my $poi (
		sort {
			($$a[4]    // 999999 )<=> ($$b[4] // 999999) ||
			($$a[2][0] // '') cmp ($$b[2][0] // '')
		} @pois )
	{
		@x = @{$$poi[9]};
		@y = @{$$poi[10]};
		if (defined ($$poi[2][0])){
			$poiname = $$poi[2][0];
			$poiname =~ s/\'/\'\'/g;
		} else {
			$poiname = '';
		}

		if (defined $$poi[3]) {
			$endlevel = $$poi[3];
		} else {
			$endlevel = 0;
		}

		if (defined $$poi[4]) {
			$cityidx = $$poi[4];
		} else {
			$cityidx = 0;
		}

		if (defined $$poi[5]) {
			$iscity = $$poi[5];
		} else {
			$iscity = '';
		}

		if (defined $$poi[6]) {
			$phone = $$poi[6];
		} else {
			$phone = '';
		}

		if (defined $$poi[7]) {
			$streetdesc = $$poi[7];
		} else {
			$streetdesc = '';
		}

		print $sqlfile "$ldr('$poiname','$$poi[1]','$iscity','$endlevel','$phone','$streetdesc',$cityidx";
		$ldr = ','; #leading char is , after first line
		print $sqlfile ",ST_GeomFromText('POINT(";
		# for geom
		print $sqlfile "$y[0] $x[0]";
		print $sqlfile ")',4167))\n"
	}
	print $sqlfile ";\n";
}

sub do_help {
	print "Usage: perl $0 [-l -s -c -x -p -i -h] filename\
	creates sql files from a mp file. Default is just numbered road segments. Options:\
		-h : print this message and exit\
		-s/-l use sufis or linzids. linzid is default. sufi processing has been untested for years\
		-c : process cities\n\t\t-i : process POIs\
		-p : process polygons. This will turn off roads\n";
}
##### Main program starts...

getopts("clsxpih", \%cmdopts);
if (!($cmdopts{s} or $cmdopts{l})){
	$cmdopts{l}=1;
}

if ($cmdopts{h}){
	do_help;
	exit;
}

# die "Under development - do not use!" unless $cmdopts{x};

if (!defined $ARGV[0]) {
	do_help;
	die "No filename specified";
}
($basefile, $basedir, $basesuff) = fileparse($ARGV[0],qr/\.[^.]*/);
$basedir = Cwd::realpath($basedir);
if ($basedir =~ m|/$nzogps(.*)$|) {
	if ($1 ne ""){
		$basedir =~ s/$1//;
	}
	$basedir .= '/';
} else {
	print STDERR "$nzogps not found in path. Unlikely to find numbering files...\n";
}
$basefile = lc $basefile;

while (<>){
	
	if (/\[IMG ID\]$/){
		do_header;
		$comment = "";
	} 

	if (/\[Cities\]/){
		do_cities;
	}
	if (/;(.*)/){	#comment
		$comment .= $1."\n";
	}
	
	if (/^\[POLYGON\]$/ || /^\[RGN80\]$/){
		do_polygon;
		$comment = "";
	}
	
	if (/^\[POLYLINE\]$/ || /^\[RGN40\]$/){
		do_polyline($comment);
		$comment = "";
	}
	
	if (/^\[POI\]$/ || /^\[RGN20\]$/){
		do_poi;
		$comment = "";
	}
}

id_check;

if ($cmdopts{s}){
	$byid = \%bysufi;
} else {
	$byid = \%bylinzid;
}

if ($cmdopts{p}){
	print STDERR "Doing polygons\n";
	print STDERR "$#polys Polygons $polyelms Polygon Elements\n",
	write_poly_sql();
} else {
	print STDERR "Doing lines\n";
	write_line_sql();
}

if ($cmdopts{c}){
	my $ccnt = keys %cities;
	print STDERR "$ccnt cities\n";
	write_city_sql();
}

if ($cmdopts{i}){
	my $icnt =  $#pois;
	print STDERR "$icnt POI\n";
	write_poi_sql();
}
