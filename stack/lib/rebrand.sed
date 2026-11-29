# Generated: the renames roomkey made from its PSM-era names, for files
# a server already has (sed -E -f). Keep in step with the source rename.
s#psm-agent#roomkey-agent#g
s#psmu-#rku-#g
s#@psm([^A-Za-z0-9_]|$)#@roomkey\1#g
s#X-PSM-#X-Roomkey-#g
s#PSM-(managed|owned|written|only)#roomkey-\1#g
s#non-PSM#non-roomkey#g
s#PSM_#RK_#g
s#PSM-#RK-#g
s#psm_#rk_#g
s#psm-#roomkey-#g
s#psm\.(state|env|conf)#roomkey.\1#g
s#psmvg0#roomkeyvg0#g
s#/psm([^A-Za-z0-9_.-]|$)#/roomkey\1#g
