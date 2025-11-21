# PANAGRAM HPC CHECKPOINTING IMPLEMENTATION GUIDE

## Overview

This document provides detailed guidance for implementing checkpointing in Panagram for HPC environments. The pipeline consists of 8 sequential stages with 3 currently parallelizable stages and 3 stages that would benefit from parallelization.

## Current State

### Already Implemented Checkpoints
1. **Stage 2 (KMC Counting):** `use_existing=true` flag
2. **Stage 4 (Anchoring):** `use_existing_anchors` flag (partial - checks existence but limited skip logic)

### Missing Checkpoints
1. **Stage 3 (KMC Aggregation):** No skip mechanism
2. **Stage 5 (Chromosome Summaries):** No skip mechanism  
3. **Stage 6 (GFF Processing):** No skip mechanism
4. **Stage 7 (Mash):** No skip mechanism

## Recommended Implementation

### Priority 1: Critical (High Cost, Currently Skipped)

#### Checkpoint A: Post-KMC Aggregation

**File to check:** `kmc_bitvec/{0,1,2,...}.{kmc_pre,kmc_suf}`

**Implementation:**
```python
# In Index class, add method:
def checkpoint_kmc_agg_exists(self) -> bool:
    """Validate KMC aggregation checkpoint"""
    expected_count = int(np.ceil(self.ngenomes / 32.0))
    for i in range(expected_count):
        pre = os.path.exists(f"{self.bitvec_dir}/{i}.kmc_pre")
        suf = os.path.exists(f"{self.bitvec_dir}/{i}.kmc_suf")
        if not (pre and suf):
            return False
    return True

# In __post_init__(), add:
def skip_kmc_agg(self) -> bool:
    """Check if KMC aggregation should be skipped"""
    return (hasattr(self, 'skip_kmc_agg_if_exists') and 
            self.skip_kmc_agg_if_exists and 
            self.checkpoint_kmc_agg_exists())
```

**Integration in write() method:**
```python
def write(self):
    # ... existing metadata setup ...
    
    # Stage 2: KMC counting
    if not self.anno_only:
        if self.kmc.use_existing and all(os.path.exists(...) for ... in kmc_onehot_files):
            print("Using existing KMC databases")
            bitvec_dbs = [f"{self.bitvec_dir}/{i}" for i in range(self.kmc_bitvec_count)]
        else:
            bitvec_dbs = self._run_kmc()
    
    # Stage 3: KMC Aggregation (NEW CHECKPOINT)
    if self.skip_kmc_agg():
        print("Skipping KMC aggregation (checkpoint exists)")
        bitvec_dbs = [f"{self.bitvec_dir}/{i}" for i in range(self.kmc_bitvec_count)]
    else:
        # Existing bitvector aggregation code
        bitvec_dbs = self._run_kmc()  # Returns bitvec paths
    
    # Continue with remaining stages...
```

#### Checkpoint B: Post-Chromosome Summaries

**Files to check:** `chrs.csv`, `bins_{chr_bin_kbp}kbp.bin`

**Implementation:**
```python
def checkpoint_chr_summaries_exists(self) -> bool:
    """Validate chromosome summaries checkpoint"""
    csv_exists = os.path.exists(f"{self.prefix}/chrs.csv")
    bin_exists = os.path.exists(self.chr_bins_fname)
    # Also check that chrs.csv has occurrence columns
    if not (csv_exists and bin_exists):
        return False
    try:
        df = pd.read_csv(f"{self.prefix}/chrs.csv", index_col=["genome", "chr"])
        has_occs = any(col.startswith("total_occ_") for col in df.columns)
        return has_occs
    except:
        return False

def skip_chr_summaries(self) -> bool:
    """Check if chr summaries should be skipped"""
    return (hasattr(self, 'skip_chr_summaries_if_exists') and 
            self.skip_chr_summaries_if_exists and 
            self.checkpoint_chr_summaries_exists())
```

**Integration in write() method:**
```python
# After anchor anchoring completes
self.bitmaps = {name : KmerBitmap(...) for name in self.anchor_genomes}

if self.skip_chr_summaries():
    print("Skipping chromosome summaries (checkpoint exists)")
    # Reload metadata from CSV
    self._load_chrs()
else:
    # Existing chr summary computation
    self._compute_chr_summaries()
```

#### Checkpoint C: Post-Annotation Processing

**Files to check:** `anno/*.gene.bed.bgz{,.csi}`, `anno/*.anno.bed.bgz{,.csi}`

**Implementation:**
```python
def checkpoint_gff_processing_exists(self) -> bool:
    """Validate GFF processing checkpoint"""
    if not hasattr(self, 'gff') or len(self.gff) == 0:
        return True  # No GFF files
    
    for genome in self.gff.keys():
        gene_bgz = os.path.join(self.anno_dir, f"{genome}.gene.bed.bgz")
        gene_csi = gene_bgz + ".csi"
        if not (os.path.exists(gene_bgz) and os.path.exists(gene_csi)):
            return False
    return True

def skip_gff_processing(self) -> bool:
    """Check if GFF processing should be skipped"""
    return (hasattr(self, 'skip_gff_if_exists') and 
            self.skip_gff_if_exists and 
            self.checkpoint_gff_processing_exists())
```

**Integration in write() method:**
```python
if "gff" in self.genome_files.columns:
    if self.skip_gff_processing():
        print("Skipping GFF processing (checkpoint exists)")
    else:
        # Existing GFF processing code
        for g in self.genomes:
            self._load_gffs(g)
```

#### Checkpoint D: Mash Distance Matrix

**Files to check:** `genome_dist.tsv`

**Implementation:**
```python
def checkpoint_mash_exists(self) -> bool:
    """Validate Mash checkpoint"""
    dist_file = os.path.join(self.prefix, "genome_dist.tsv")
    if not os.path.exists(dist_file):
        return False
    try:
        df = pd.read_csv(dist_file, sep='\t', header=None)
        return len(df) > 0
    except:
        return False

def skip_mash(self) -> bool:
    """Check if Mash should be skipped"""
    return (hasattr(self, 'skip_mash_if_exists') and 
            self.skip_mash_if_exists and 
            self.checkpoint_mash_exists())
```

**Integration in write() method:**
```python
if self.skip_mash():
    print("Skipping Mash distance computation (checkpoint exists)")
else:
    self._run_mash()
```

### Priority 2: Configuration Additions

Add to Index dataclass:
```python
@dataclasses.dataclass
class Index:
    # ... existing fields ...
    
    # Checkpointing flags (Priority 1)
    skip_kmc_agg_if_exists: bool = field(
        default=False, 
        help="Skip KMC aggregation if checkpoint exists"
    )
    skip_chr_summaries_if_exists: bool = field(
        default=False,
        help="Skip chromosome summaries if checkpoint exists"
    )
    skip_gff_if_exists: bool = field(
        default=False,
        help="Skip GFF processing if checkpoint exists"
    )
    skip_mash_if_exists: bool = field(
        default=False,
        help="Skip Mash if checkpoint exists"
    )
    
    # Future enhancements
    checkpoint_every_stage: bool = field(
        default=False,
        help="Write checkpoint after every stage"
    )
    checkpoint_timeout_minutes: int = field(
        default=0,
        help="Write checkpoint every N minutes (0 = disabled)"
    )
```

Add to TOML config:
```toml
# Checkpointing configuration
[checkpointing]
skip_kmc_agg_if_exists = false
skip_chr_summaries_if_exists = false
skip_gff_if_exists = false
skip_mash_if_exists = false
```

### Priority 3: Additional Parallelization (Moderate Effort)

#### Stage 5: Chromosome Summaries by Chromosome

Currently sequential. Could parallelize with:
```python
def _compute_chr_summaries_parallel(self, processes=4):
    """Compute chromosome summaries in parallel"""
    
    def compute_single_chr(args):
        genome, chrom, size, bitmaps, lowres_step = args
        occs = bitmaps[genome].query(chrom, 0, size, lowres_step).sum(axis=1)
        counts = self.count_occs(occs)
        
        # Compute binned counts
        coords = self.chr_bin_coords(genome, chrom)
        bin_counts = []
        for i, c in coords.iterrows():
            st = c["start"] // self.lowres_step
            en = c["end"] // self.lowres_step
            bin_counts.append(self.count_occs(occs[st:en]))
        
        return ((genome, chrom), counts, bin_counts)
    
    chr_args = [
        (g, c, self.chrs.loc[(g,c), "size"], self.bitmaps, self.lowres_step)
        for (g, c) in self.chrs.index if self.chrs.loc[(g,c), "size"] > 0
    ]
    
    self.chrs[self._total_occ_idx] = 0
    chr_bins_data = []
    
    with mp.Pool(processes=processes) as pool:
        for (genome, chrom), counts, bin_counts in pool.imap_unordered(
            compute_single_chr, chr_args, chunksize=2
        ):
            self.chrs.loc[(genome, chrom), self._total_occ_idx] = counts
            chr_bins_data.append(bin_counts)
    
    # Write binary bin file
    with open(self.chr_bins_fname, "wb") as f:
        for bin_count in chr_bins_data:
            for bc in bin_count:
                f.write(bc.tobytes())
```

#### Stage 6: GFF Processing by Genome

Currently sequential. Could parallelize with:
```python
def _load_gffs_parallel(self, processes=4):
    """Process GFF files in parallel"""
    
    def process_gff(args):
        genome, fname, self_params = args
        # Process GFF file, return tabix files
        # ... (extract _load_gffs() logic) ...
        return genes_df, annos_df
    
    gff_args = [
        (g, self.genome_files.loc[g, "gff"], self.params)
        for g in self.genomes if pd.notna(self.genome_files.loc[g, "gff"])
    ]
    
    with mp.Pool(processes=processes) as pool:
        for genome, (genes_df, annos_df) in pool.imap_unordered(
            process_gff, gff_args
        ):
            self._write_tabix(genes_df, genome, "gene")
            self._write_tabix(annos_df, genome, "anno")
            # Update chromosome occurrence counts
            # ... (extract gene counting logic) ...
```

### Priority 4: Validation & Cleanup

Add method to validate checkpoints:
```python
def validate_all_checkpoints(self):
    """Validate all checkpoint files for corruption"""
    print("Validating checkpoints...")
    
    checks = {
        "KMC count": self.checkpoint_kmc_count_valid,
        "KMC onehot": self.checkpoint_kmc_onehot_valid,
        "KMC bitvec": self.checkpoint_kmc_agg_exists,
        "Anchors": self.checkpoint_anchors_valid,
        "Chr summaries": self.checkpoint_chr_summaries_exists,
        "GFF": self.checkpoint_gff_processing_exists,
        "Mash": self.checkpoint_mash_exists,
    }
    
    for name, check_func in checks.items():
        status = "✓" if check_func() else "✗"
        print(f"  {status} {name}")

def clean_incomplete_checkpoints(self):
    """Remove partial/incomplete checkpoint files"""
    print("Cleaning incomplete checkpoints...")
    # Add logic to detect and remove incomplete files
```

## HPC Workflow Integration Example

```bash
#!/bin/bash
#SBATCH --job-name=panagram
#SBATCH --nodes=1
#SBATCH --cpus-per-task=16
#SBATCH --mem=32G
#SBATCH --time=12:00:00
#SBATCH --checkpointdir=/tmp/panagram_checkpoints

# Create config with checkpoint flags
cat > config_hpc.toml << 'TOML'
k = 21
prefix = "/scratch/user/panagram"
processes = 16

[kmc]
processes = 8
threads = 4
memory = 8
use_existing = true

[checkpointing]
skip_kmc_agg_if_exists = true
skip_chr_summaries_if_exists = true
skip_gff_if_exists = true
skip_mash_if_exists = true

[fasta]
# ... genome paths ...
TOML

# Run with checkpointing
srun panagram index config_hpc.toml 2>&1 | tee panagram.log

# If interrupted, just rerun - it will skip completed stages
```

## Testing Checkpoints

```python
# Unit tests to add to test suite
def test_checkpoint_kmc_agg():
    """Test that checkpoint detection works"""
    # Create mock checkpoint files
    # Verify skip flag prevents re-computation
    pass

def test_checkpoint_chr_summaries():
    """Test chr summaries checkpoint"""
    pass

def test_checkpoint_gff():
    """Test GFF checkpoint"""
    pass

def test_checkpoint_mash():
    """Test Mash checkpoint"""
    pass

def test_mixed_checkpoints():
    """Test resuming from middle of pipeline"""
    pass

def test_corrupted_checkpoint():
    """Test recovery from corrupted files"""
    pass
```

## Timeline for Implementation

### Phase 1 (Week 1): Core Checkpointing
- Add checkpoint detection methods
- Implement skip logic for stages 3, 5, 6, 7
- Add dataclass fields
- Integration testing

### Phase 2 (Week 2): Optional Parallelization
- Add chromosome-level parallelization (stage 5)
- Add genome-level parallelization (stage 6)
- Performance testing

### Phase 3 (Week 3): Production Hardening
- Add validation functions
- Add checkpoint cleanup utilities
- Documentation + examples
- HPC integration testing

## Expected Impact

### Without Checkpointing
- Job failure at hour 8 = restart entire 10-hour pipeline
- Total waste: 18 hours for failed job

### With Checkpointing
- Job failure at hour 8 = restart from hour 6 checkpoint
- Total waste: 8 hours for failed job
- 55% reduction in wasted compute

### With Additional Parallelization (stages 5-6)
- Stage 5: 30-60 min → 10-15 min (4-6x speedup with 4 processes)
- Stage 6: 10-20 min → 5-10 min (2x speedup with 4 processes)
- Total pipeline: 7-10 hours → 5-7 hours (20-30% improvement)
- Plus reduced wasted compute from checkpointing

## Validation Checklist

- [ ] Checkpoint files are created correctly
- [ ] Checkpoints can be detected after pipeline restart
- [ ] Skipping works without data loss or duplication
- [ ] Incomplete checkpoints are handled gracefully
- [ ] Mixed checkpoint states work (some complete, some incomplete)
- [ ] File permissions preserved across checkpoint/resume
- [ ] Memory usage consistent across resume point
- [ ] Output files identical whether run straight-through or with checkpoints
