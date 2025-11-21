#!/bin/bash
# Test script for panagram-hpc checkpointing
# This creates small synthetic genomes and tests checkpoint/resume functionality

set -e

TEST_DIR="test_checkpoint_run"
echo "=== Panagram HPC Checkpointing Test ==="
echo ""

# Cleanup previous test
if [ -d "$TEST_DIR" ]; then
    echo "Cleaning up previous test directory..."
    rm -rf "$TEST_DIR"
fi

mkdir -p "$TEST_DIR/genomes"

# Generate small synthetic FASTA files (2 tiny genomes)
echo "Generating synthetic test genomes..."

cat > "$TEST_DIR/genomes/genome1.fa" << 'EOF'
>chr1
ATCGATCGATCGATCGATCGATCGATCGATCGATCGATCGATCGATCGATCGATCGATCG
GCTAGCTAGCTAGCTAGCTAGCTAGCTAGCTAGCTAGCTAGCTAGCTAGCTAGCTAGCTA
>chr2
AAAACCCCGGGGTTTTAAAACCCCGGGGTTTTAAAACCCCGGGGTTTTAAAACCCCGGGG
EOF

cat > "$TEST_DIR/genomes/genome2.fa" << 'EOF'
>chr1
ATCGATCGATCGATCGATCGATCGATCGATCGATCGATCGATCGATCGATCGATCGATCG
TTTTAAAACCCCGGGGTTTTAAAACCCCGGGGTTTTAAAACCCCGGGGTTTTAAAACCCC
>chr2
GGGGTTTTAAAACCCCGGGGTTTTAAAACCCCGGGGTTTTAAAACCCCGGGGTTTTAAAA
EOF

# Create config file
cat > "$TEST_DIR/config.toml" << EOF
k = 21
prefix = "$TEST_DIR/output"
processes = 1
lowres_step = 100
chr_bin_kbp = 1

[kmc]
memory = 2
processes = 1
threads = 1

[fasta]
genome1 = "$TEST_DIR/genomes/genome1.fa"
genome2 = "$TEST_DIR/genomes/genome2.fa"
EOF

echo "Config file created: $TEST_DIR/config.toml"
echo ""

# Test 1: Full run
echo "=========================================="
echo "TEST 1: Full pipeline run (no checkpoints)"
echo "=========================================="
echo ""

python -c "
from panagram.index import Index
idx = Index(input='$TEST_DIR/config.toml')
idx.run()
print('TEST 1: SUCCESS')
"

echo ""
ls -la "$TEST_DIR/output/" 2>/dev/null || echo "Output directory not found"
echo ""

# Test 2: Resume run (should skip everything)
echo "=========================================="
echo "TEST 2: Resume run (should skip all stages)"
echo "=========================================="
echo ""

python -c "
from panagram.index import Index
idx = Index(input='$TEST_DIR/config.toml')
idx.resume = True
idx.run()
print('TEST 2: SUCCESS')
"

echo ""

# Test 3: Simulate partial failure - delete mash output
echo "=========================================="
echo "TEST 3: Partial resume (delete mash, re-run)"
echo "=========================================="
echo ""

echo "Deleting genome_dist.tsv to simulate partial completion..."
rm -f "$TEST_DIR/output/genome_dist.tsv"

python -c "
from panagram.index import Index
idx = Index(input='$TEST_DIR/config.toml')
idx.resume = True
idx.run()
print('TEST 3: SUCCESS')
"

echo ""
echo "Verifying genome_dist.tsv was regenerated..."
if [ -f "$TEST_DIR/output/genome_dist.tsv" ]; then
    echo "SUCCESS: genome_dist.tsv regenerated"
else
    echo "FAILED: genome_dist.tsv not found"
    exit 1
fi

echo ""
echo "=========================================="
echo "ALL TESTS PASSED!"
echo "=========================================="
