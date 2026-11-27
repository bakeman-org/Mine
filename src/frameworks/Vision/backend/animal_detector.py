# SPDX-License-Identifier: MIT
"""EfficientDet-Lite0 inference on an oriented, scaled RGB frame from Vision."""
from pathlib import Path
import struct
import sys


def main():
    model, dependencies = map(Path, sys.argv[1:])
    sys.path.insert(0, str(dependencies))
    import numpy as np
    from tflite_runtime.interpreter import Interpreter

    size = 320 * 320 * 3
    payload = sys.stdin.buffer.read(size)
    if len(payload) != size:
        raise ValueError('Expected one 320 by 320 RGB image')
    detector = Interpreter(model_path=str(model), num_threads=2)
    detector.allocate_tensors()
    inputs = detector.get_input_details()
    if len(inputs) != 1 or tuple(inputs[0]['shape']) != (1, 320, 320, 3) or inputs[0]['dtype'] != np.uint8:
        raise ValueError('Unexpected detector input')
    output = {d['name']: d['index'] for d in detector.get_output_details()}
    detector.set_tensor(inputs[0]['index'], np.frombuffer(payload, dtype=np.uint8).reshape((1, 320, 320, 3)))
    detector.invoke()
    count = int(detector.get_tensor(output['StatefulPartitionedCall:0'])[0])
    scores = detector.get_tensor(output['StatefulPartitionedCall:1'])[0]
    categories = detector.get_tensor(output['StatefulPartitionedCall:2'])[0]
    boxes = detector.get_tensor(output['StatefulPartitionedCall:3'])[0]
    rows = bytearray()
    for score, category, box in zip(scores[:count], categories[:count], boxes[:count]):
        if category in (16, 17) and score >= 0.25:
            rows.extend(struct.pack('<I5f', int(category), float(score), *box))
    sys.stdout.buffer.write(rows)


if __name__ == '__main__':
    main()
