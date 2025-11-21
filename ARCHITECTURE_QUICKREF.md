# PANAGRAM ARCHITECTURE - QUICK REFERENCE

## Pipeline Overview (8 Stages)

```
INDEXING PHASE (panagram index)
├─ Stage 1: Parse config + init metadata (files: chrs.csv)
├─ Stage 2: K-mer counting with KMC ⭐ EXPENSIVE (3-4 hours) - PARALLELIZABLE
├─ Stage 3: KMC aggregation (merge per-genome DBs) ⭐ EXPENSIVE (1-2 hours) - SEQUENTIAL
├─ Stage 4: Create anchor bitmaps ⭐ EXPENSIVE (2-3 hours) - PARALLELIZABLE  
├─ Stage 5: Chromosome summaries ⭐ EXPENSIVE (30-60 min) - SEQUENTIAL
├─ Stage 6: GFF annotation processing (10-20 min) - SEQUENTIAL
├─ Stage 7: Mash genome distances (5-10 min) - PARALLELIZABLE
└─ Stage 8: Save config (panagram.toml)

VISUALIZATION PHASE (panagram view)
└─ Interactive Dash server with real-time bitmap queries
```

## Key Files

| File | Lines | Purpose | Parallelizable |
|------|-------|---------|---|
| `index.py` | 901 | Pipeline + KmerBitmap class | Partial (stages 2,4,7) |
| `view.py` | 1906 | Web visualization | N/A (read-only) |
| `__main__.py` | 127 | CLI interface | N/A |

## Main Classes

### Index
- Orchestrates entire pipeline
- Manages metadata (DataFrames: chrs, genomes, chr_occ, genome_occ)
- Methods: `write()`, `query_bitmap()`, `query_genes()`, `query_anno()`
- Configuration via TOML file or stored panagram.toml

### KmerBitmap  
- Per-genome anchor genome bitmap handler
- Two resolutions: step=1 (full) and step=lowres_step (low-res)
- BGZ compressed + Tabix-indexed
- Methods: `query(chrom, start, end, step)` → numpy array

## Output Structure

```
<prefix>/
├── panagram.toml                    # Configuration
├── chrs.csv                         # Chromosome metadata + occurrence counts
├── bins_200kbp.bin                  # Binary bin occurrence data
├── genome_dist.tsv                  # Pairwise Mash distances
├── kmc_count/{genome}.*             # Per-genome k-mer counts
├── kmc_onehot/{genome}.*            # Per-genome one-hot encoded
├── kmc_bitvec/{0,1,2,...}.*         # Merged bitvectors (max 32 genomes each)
├── anchors/
│   ├── genome1.1.bgz                # Full-resolution bitmap
│   ├── genome1.1.gzi                # BGZ block index
│   ├── genome1.100.bgz              # Low-resolution bitmap
│   └── genome1.100.gzi
├── anno/
│   ├── genome1.gene.bed.bgz         # Gene annotations (tabix)
│   ├── genome1.gene.bed.bgz.csi     # Gene index
│   ├── genome1.anno.bed.bgz         # Other annotations
│   └── genome1.anno.bed.bgz.csi
└── tmp/, mash/
```

## Configuration (TOML Format)

```toml
k = 21                              # K-mer length
prefix = "."                        # Output directory
processes = 5                       # Parallel processes (stages 2, 4)
lowres_step = 100                   # Step size for low-res bitmap (nt)
chr_bin_kbp = 200                   # Chromosome bin size (kb)
gff_anno_types = ["exon", "CDS"]    # GFF feature types to track

[kmc]
memory = 10      # Memory per KMC process (GB)
processes = 5    # KMC parallel processes
threads = 4      # Threads per KMC process
use_existing = false # Reuse cached KMC counts

[fasta]
genome_id = "path/to/genome.fa"

[gff]
genome_id = "path/to/genome.gff"
```

## Parallelization Strategy

### Currently Implemented
- **Stage 2 (KMC):** `mp.Pool` with `imap()` over genomes
- **Stage 4 (Anchoring):** `mp.Pool` with `imap_unordered()` over anchor genomes

### Sequential (Can't parallelize)
- **Stage 3 (Aggregation):** KMC tool limitation (32-genome max per bitvector)
- **Stage 5 (Chr Summaries):** Iterates per chromosome
- **Stage 6 (GFF):** Iterates per genome sequentially

### Parallelizable But Not Implemented
- **Stage 5:** Could parallelize by chromosome
- **Stage 6:** Could parallelize by genome
- **Stage 7 (Mash):** Already parallel internally

## Expensive Operations Summary

| Operation | Time | Bottleneck | Notes |
|-----------|------|-----------|-------|
| KMC counting | 3-4h | Disk I/O + CPU | Per-genome processing |
| KMC aggregation | 1-2h | Disk I/O | Cannot parallelize across groups |
| Anchor anchoring | 2-3h | Sequence I/O + bit packing | Per-genome parallel |
| Chr summaries | 30-60m | Bitmap queries | Per-chromosome sequential |
| GFF processing | 10-20m | Gene queries | Per-genome sequential |
| Mash distances | 5-10m | Sketching | O(N²) pairwise |
| **Total** | **~7-10 hours** | Variable | Highly dependent on genome sizes |

## Checkpointing for HPC

Critical checkpoints for resume capability:

```
Checkpoint 1: kmc_count/*.{kmc_pre,kmc_suf}
  → Skip flag: use_existing=True ✓ (IMPLEMENTED)

Checkpoint 2: kmc_bitvec/*.{kmc_pre,kmc_suf}
  → Skip flag: (NEEDS IMPLEMENTATION)

Checkpoint 3: anchors/{genome}.*.{bgz,gzi}
  → Skip flag: use_existing_anchors ✓ (PARTIAL)

Checkpoint 4: chrs.csv + bins_{kbp}.bin
  → Skip flag: (NEEDS IMPLEMENTATION)

Checkpoint 5: anno/*.bed.bgz{,.csi}
  → Skip flag: (NEEDS IMPLEMENTATION)

Checkpoint 6: genome_dist.tsv
  → Skip flag: (NEEDS IMPLEMENTATION)
```

## Data Structures

### chrs DataFrame
```
Index: (genome, chr)
Columns: id, size, total_occ_1...N, gene_occ_1...N
```

### chr_occ DataFrame  
```
Index: (genome, chr)
Columns: MultiIndex (type: total/gene, occurrence: 1-N)
```

### Bitmap Output (BGZ + Index)
```
Binary format: ceil(ngenomes/8) bytes per k-mer position
Compression: BGzip blocks
Indexing: Custom .gzi format with block offsets
```

## Limits & Known Issues

- **32 Genome Limit:** KMC bitvector (can partition genomes)
- **Max Chr Size:** ~250 MB (mentioned in README)
- **No Incremental Updates:** Adding genome requires re-running stages 2-6
- **Sequential Bottlenecks:** Stages 3, 5, 6 cannot parallelize well
- **BGZ Indexing:** Single-threaded (sequential stage 4 finalization)

## Entry Points

```bash
# Preprocessing
panagram index config.toml

# Visualization  
panagram view index_dir/ [genome] [chrom] [start] [end]

# CLI Query
panagram bitdump index_dir/ genome chrom [start] [end] [step]
```

## Key Dependencies

- **KMC:** K-mer counting (external binary)
- **Mash:** Genome sketching/distances (external binary)
- **Samtools:** FASTA indexing (external)
- **Tabix:** Annotation indexing (external)
- **BGZip:** Compression (external)
- **Pandas:** Data management
- **NumPy:** Array operations
- **PyBioTools:** FASTA/GFF parsing
- **Dash/Plotly:** Web visualization
- **SciPy:** Phylogenetic clustering

## Memory Characteristics

- **Peak:** ~1-2 GB (during anchoring)
- **Per-genome working set:** ~200 MB
- **Bitmap access:** Memory-mapped (minimal footprint at query time)
- **Visualization:** Depends on region size (typically <500 MB)

## Disk I/O Patterns

- **Sequential writes:** BGZ compression (primary bottleneck)
- **Sequential reads:** FASTA files, KMC databases
- **Random access:** Rare during indexing (tabix queries in visualization phase)

## Performance Tips

1. Increase `kmc.processes` for faster stage 2 (genome count)
2. Increase `processes` for faster stage 4 (anchoring)
3. Ensure sufficient disk space: ~3-5x input genome size
4. Use fast storage for temp directory (SSD recommended)
5. Reuse KMC counts: `use_existing=true` in [kmc] section
6. Reuse anchors: use `use_existing_anchors` flag
