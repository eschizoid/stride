import Gate
import GateFrame
import GateLook
import GateStill
import GateUpdateBoard
import GateUpdateList
import GateUpdateLists
import GateUpdateMap
import GateUpdateTrace
import Shapes

# The root of the window's gates: the runner starts here for every expect
# that lays fixtures out (tools/roc-viz.sh). main.roc imports none of them,
# since roc evaluates a module's constants when it builds what imports it,
# and the fixtures of every athlete, size and face take gigabytes.
GateAll :: [].{}
