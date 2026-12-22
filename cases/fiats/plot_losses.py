"""Python script for plotting loss curves for the Fiats examples."""

import matplotlib.pyplot as plt

labels = {"main": "Reference", "enzyme": "Enzyme"}
losses = {label: [] for label in labels}
times = {label: [] for label in labels}

for label in labels:
    with open(f"../../dependencies/fiats-{label}/cost.plt") as f:
        lines = f.readlines()
    for line in lines[1:]:
        loss, time = line.split()[1:3]
        losses[label].append(float(loss))
        times[label].append(float(time))

fig, axes = plt.subplots()
for label, name in labels.items():
    axes.semilogy(times[label], losses[label], label=name)
axes.grid(True)
axes.legend()
axes.set_xlabel(r"CPU time [$\mathrm{s}$]")
axes.set_ylabel(r"Training loss")
plt.savefig("../../paper/fiats_losses.png", bbox_inches="tight")
