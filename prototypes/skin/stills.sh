#!/bin/zsh
# stills.sh : the three hero pictures of the one body, 3840x2160. The body must be in work/ (made by life.sh).
cd ${0:h}; . ./law.sh; mkdir -p out; H="room=4.5 w=3840 h=2160 calm=2"
./run see body=work/life/0430.body ${=H} $LIGHT samples=768 fine=1 wall=0.5 eye=70,18,1.68 out=out/1_whole.png
./run see body=work/lifeB.body ${=H} $LIGHT back=2.2 key=1.8 samples=768 fine=2 wall=0.5 on=2 eye=180,60,0.5 out=out/2_heart.png
./run see body=work/lifeB.body ${=H} $LIGHT back=1.5 key=0.8 sky=0.25 samples=768 fine=2 wall=0.6 focal=1.3 from=-35.96034,70.78203,-67.67207 to=-12.856394,79.44724,-27.35976 out=out/3_chamber.png
for f in 1_whole 2_heart 3_chamber; do sips -Z 1400 -s format jpeg -s formatOptions 90 out/$f.png --out out/$f.jpg > /dev/null; done
