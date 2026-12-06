"""Run the native lease daemon unprivileged with fake power commands and socket."""
from pathlib import Path
import os, socket, subprocess, tempfile, time, unittest

SOURCE = Path(__file__).resolve().parents[1] / "helper/lid-helper.c"

class HelperTest(unittest.TestCase):
    def test_lease_battery_crash_recovery(self):
        with tempfile.TemporaryDirectory() as folder:
            d = Path(folder)
            state, power, marker = (d/'state', d/'power', d/'marker')
            state.write_text('0'); power.write_text('Battery Power 80%')
            pmset = d/'pmset'
            pmset.write_text(f"""#!/bin/sh
case "$*" in
 '-g batt') echo "$(cat {power})";;
 '-a disablesleep 1') echo 1 > {state};;
 '-a disablesleep 0') echo 0 > {state};;
 *) exit 1;;
esac
""")
            ioreg = d/'ioreg'
            ioreg.write_text(f"""#!/bin/sh
if test "$(cat {state})" = 1; then echo '"SleepDisabled" = Yes'; else echo '"SleepDisabled" = No'; fi
""")
            for p in (pmset, ioreg): p.chmod(0o755)
            src = (SOURCE.read_text().replace('/usr/bin/pmset',str(pmset))
                   .replace('/usr/sbin/ioreg',str(ioreg)).replace('/var/db/com.grantjenks.caffeine-lid-preview.owned',str(marker))
                   .replace('geteuid() != 0 || ', '').replace('st.st_uid != 0','st.st_uid != geteuid()')
                   .replace('launch_activate_socket("Listener", &fds, &count) != 0 || count != 1',
                            '(fds = malloc(sizeof(int)), fds[0] = atoi(getenv("TEST_LISTENER")), count = 1, 0) != 0 || count != 1'))
            c = d/'helper.c'; c.write_text(src)
            daemon = d/'helper'; subprocess.run(['clang','-Wall','-Wextra','-Werror',str(c),'-o',str(daemon)],check=True)
            listener = socket.socket(socket.AF_UNIX); listener.bind(str(d/'sock')); listener.listen()
            def start():
                return subprocess.Popen([str(daemon),str(os.getuid())],pass_fds=(listener.fileno(),),
                                        env={**os.environ,'TEST_LISTENER':str(listener.fileno())})
            def connect():
                client=socket.socket(socket.AF_UNIX); client.connect(str(d/'sock')); return client
            def wait(expected):
                for _ in range(80):
                    if state.read_text().strip() == expected: return
                    time.sleep(.05)
                self.fail(f'expected {expected}, actual {state.read_text()}')
            proc = start()
            try:
                with connect() as c:
                    wait('1')
                    self.assertTrue(marker.exists())
                    power.write_text('Battery Power 10%'); wait('0')
                    power.write_text('Battery Power 80%'); wait('1')
                    state.write_text('0'); wait('1')
                wait('0')
                with connect() as c:
                    wait('1'); proc.kill(); proc.wait(); self.assertTrue(marker.exists())
                proc = start(); wait('0')
                self.assertFalse(marker.exists())
                with connect() as c: wait('1')
                wait('0')
                state.write_text('1')
                with connect() as c:
                    c.settimeout(4)
                    self.assertEqual(c.recv(1), b'')
                self.assertEqual(state.read_text().strip(),'1')
            finally:
                if proc.poll() is None: proc.terminate(); proc.wait(timeout=5)
                listener.close()
if __name__ == '__main__': unittest.main()
