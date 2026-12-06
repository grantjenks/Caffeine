"""Exercise watchdog state transitions with a fake pmset; never change system power."""
from pathlib import Path
import json, os, re, subprocess, tempfile, time, unittest

SOURCE = Path(__file__).resolve().parents[1] / "src/Caffeine/Classes/CAAppDelegate.m"
def script_text():
    chunk = SOURCE.read_text().split('NSString *script = [NSString stringWithFormat:',1)[1].split('getpid(), lease.processIdentifier]',1)[0]
    return ''.join(json.loads(s) for s in re.findall(r'@?("(?:[^"\\]|\\.)*")',chunk))

class WatchdogTest(unittest.TestCase):
    def test_transitions_and_cleanup(self):
        with tempfile.TemporaryDirectory() as d:
            d = Path(d)
            state = d/'state'; state.write_text('0')
            power = d/'power'; power.write_text('AC Power 100%')
            log = d/'log'; log.write_text('')
            mock = d/'pmset'
            mock.write_text(f"""#!/bin/sh
case "$*" in
 '-g batt') cat {power};;
 '-g') echo "SleepDisabled $(cat {state})";;
 '-a disablesleep 1') echo 1 > {state}; echo 1 >> {log};;
 '-a disablesleep 0') echo 0 > {state}; echo 0 >> {log};;
 *) exit 1;;
esac
""")
            mock.chmod(0o755)
            ioreg = d/'ioreg'
            ioreg.write_text(f'''#!/bin/sh
if test "$(cat {state})" = 1; then echo '"SleepDisabled" = Yes'; else echo '"SleepDisabled" = No'; fi
''')
            ioreg.chmod(0o755)
            def wait_state(expected):
                for _ in range(100):
                    if state.read_text().strip() == expected: return
                    time.sleep(.02)
                self.fail(f"expected {expected}; got {state.read_text()}")
            def start():
                lease = subprocess.Popen(['/bin/sleep','60'])
                script = (script_text().replace('%d',str(os.getpid()),1)
                         .replace('%d',str(lease.pid),1)
                         .replace('%%','%')
                         .replace('/usr/bin/pmset',str(mock))
                         .replace('/usr/sbin/ioreg',str(ioreg))
                         .replace('/bin/sleep 2','/bin/sleep 0.05'))
                proc = subprocess.Popen(['/bin/sh','-c',script],stderr=subprocess.PIPE)
                return lease,proc
            lease,proc = start()
            try:
                wait_state('1')
                power.write_text('Battery Power 50%')
                # Simulate macOS clearing the override during unplugging.
                state.write_text('0'); wait_state('1')
                power.write_text('Battery Power 10%'); wait_state('0')
                power.write_text('AC Power'); wait_state('1')
                lease.terminate(); lease.wait()
                _, err = proc.communicate(timeout=3)
                self.assertEqual(proc.returncode,0,err)
                wait_state('0')
                self.assertEqual(log.read_text().split(),['1','1','0','1','0'])
            finally:
                if lease.poll() is None: lease.terminate(); lease.wait()
                if proc.poll() is None: proc.terminate(); proc.communicate(timeout=3)
            state.write_text('1')
            lease,proc = start()
            try:
                _, err = proc.communicate(timeout=3)
                self.assertNotEqual(proc.returncode,0)
                self.assertEqual(state.read_text(),'1')
                self.assertIn(b'already disabled',err)
            finally:
                lease.terminate(); lease.wait()
if __name__ == "__main__": unittest.main()
