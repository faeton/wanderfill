// Copy buttons on code blocks. The page reads and works without this file.
document.querySelectorAll(".code pre").forEach((pre) => {
  if (!navigator.clipboard) return;
  const b = document.createElement("button");
  b.type = "button";
  b.className = "copy";
  b.textContent = "Copy";
  b.addEventListener("click", async () => {
    // Comment lines (# ...) are left out, so a pasted block runs as is.
    const text = pre.innerText.split("\n").filter((l) => !/^\s*#/.test(l)).join("\n").trim();
    try {
      await navigator.clipboard.writeText(text);
      b.textContent = "Copied";
    } catch {
      b.textContent = "Select and copy";
    }
    setTimeout(() => (b.textContent = "Copy"), 1800);
  });
  pre.parentElement.appendChild(b);
});
