# train.py - train the tiny CNN that the FPGA will run
# Model MUST match the hardware:
# Conv2d(1->8, 3x3, no padding) -> ReLU -> MaxPool 2x2 -> Flatten -> Linear(1352->10)

import torch
import torch.nn as nn
from torchvision import datasets, transforms

torch.manual_seed(0)  # same results every run

# ToTensor() turns 0..255 pixels into 0.0..1.0 (divide by 255).
# NO Normalize(mean, std) - the hardware doesn't do it.
tf = transforms.ToTensor()
train_set = datasets.MNIST("data", train=True,  download=True, transform=tf)
test_set  = datasets.MNIST("data", train=False, download=True, transform=tf)

train_loader = torch.utils.data.DataLoader(train_set, batch_size=64, shuffle=True)
test_loader  = torch.utils.data.DataLoader(test_set,  batch_size=1000)


class TinyCNN(nn.Module):
    def __init__(self):
        super().__init__()
        self.conv1 = nn.Conv2d(1, 8, kernel_size=3)  # 28x28 -> 8x26x26 (padding=0)
        self.pool  = nn.MaxPool2d(2)                  # 26x26 -> 13x13
        self.fc    = nn.Linear(8 * 13 * 13, 10)       # 1352 -> 10 scores

    def forward(self, x):
        x = torch.relu(self.conv1(x))
        x = self.pool(x)
        x = torch.flatten(x, 1)   # order: filter, row, col  (matches pool RAM layout)
        return self.fc(x)          # raw scores; argmax picks the digit

model = TinyCNN()
print(model)


loss_fn   = nn.CrossEntropyLoss()                      # "how wrong was the guess?"
optimizer = torch.optim.Adam(model.parameters(), lr=1e-3)  # "how to nudge the weights"

def test_accuracy():
    model.eval()
    correct = 0
    with torch.no_grad():
        for imgs, labels in test_loader:
            correct += (model(imgs).argmax(1) == labels).sum().item()
    model.train()
    return 100.0 * correct / len(test_set)


EPOCHS = 5
for epoch in range(EPOCHS):
    for imgs, labels in train_loader:
        optimizer.zero_grad()          # clear last step's corrections
        loss = loss_fn(model(imgs), labels)  # guess, measure error
        loss.backward()                # figure out which way to nudge each weight
        optimizer.step()               # nudge them
    print(f"epoch {epoch + 1}/{EPOCHS}  loss {loss.item():.3f}  test acc {test_accuracy():.2f}%")


torch.save(model.state_dict(), "cnn_mnist.pt")
print("saved cnn_mnist.pt")
print("conv1.weight", tuple(model.conv1.weight.shape), " fc.weight", tuple(model.fc.weight.shape))
