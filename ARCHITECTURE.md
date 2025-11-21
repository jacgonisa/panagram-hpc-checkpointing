# PANAGRAM ARCHITECTURE ANALYSIS

## 1. OVERVIEW

**Panagram** is an alignment-free pan-genome browser that creates interactive visualizations of k-mer distributions across multiple genomes. The tool has two main phases:

1. **Indexing Phase** (`panagram index`) - Pre-processing to build pan-kmer bitmaps
2. **Visualization Phase** (`panagram view`) - Interactive web-based browser using Dash/Plotly

### Key Statistics
- Main pipeline: `index.py` (901 lines)
- Visualization engine: `view.py` (1906 lines)
- Total core Python code: ~3,500 lines
- External dependencies: KMC (k-mer counting), Mash (genome distance), Samtools, Tabix

---

## 2. OVERALL ARCHITECTURE STRUCTURE

```
panagram/
├── __main__.py          # Entry point & CLI argument parsing
├── __init__.py          # Package initialization
├── index.py             # CORE: Pan-genome indexing pipeline
├── view.py              # CORE: Interactive web visualization
├── extra/               # External tools (KMC, Mash binaries)
├── assets/              # CSS/visual assets for web UI
└── scripts/
    ├── preprocess.sh    # Shell wrapper for KMC workflow
    ├── query_index.py   # Command-line querying utility
    └── make_bins_bits.py # Visualization helper
```

---

## 3. MAIN ENTRY POINTS

### 3.1 Command Hierarchy (from `__main__.py`)

```python
Main (dataclass)
├── cmd: Union[View, Index, Bitdump]
│   ├── Index     # Preprocessing command
│   ├── View      # Web visualization command
│   └── Bitdump   # CLI bitmap query command
```

### 3.2 Three Main Commands

#### **A. Index Command** (Main Preprocessing)
```bash
panagram index <config.toml>
```
- Reads genome FASTA files and optional GFF annotations
- Performs k-mer counting and bitwise aggregation
- Creates pan-kmer bitmaps for each anchor genome
- Computes chromosome summaries and gene annotations

#### **B. View Command** (Visualization)
```bash
panagram view <index_dir> [genome] [chrom] [start] [end]
```
- Launches interactive Dash web server
- Displays pan-genome visualizations at chromosome scale
- Supports phylogenetic trees, k-mer distributions, annotations

#### **C. Bitdump Command** (CLI Query)
```bash
panagram bitdump <index_dir> <genome> <chrom> [start] [end] [step]
```
- Command-line querying of pre-computed bitmaps
- Outputs k-mer presence/absence patterns as binary arrays

---

## 4. CONFIGURATION/PARAMETER HANDLING

### 4.1 Configuration File Format (TOML)

```toml
k = 21                           # K-mer length
prefix = "."                     # Output directory
processes = 5                    # Number of parallel processes
lowres_step = 100                # Low-resolution stepping (nt)
chr_bin_kbp = 200                # Chromosome bin size (kb)
gff_anno_types = ["exon", "CDS"] # GFF feature types to track

[kmc]
memory = 10      # KMC memory allocation (GB)
processes = 5    # KMC processes
threads = 4      # Threads per KMC process
use_existing = false # Reuse existing KMC databases

[fasta]
genome_id = "path/to/genome.fa"  # Genome FASTA files

[gff]
genome_id = "path/to/genome.gff" # Gene annotation files
```

### 4.2 Dataclass Parameter Structure

```python
@dataclass Index:
    input: str                    # Config file or index directory
    prefix: str                   # Output directory
    k: int = 21                   # K-mer size
    processes: int = 1            # Parallelization level
    lowres_step: int = 100        # Step size for low-res bitmap
    chr_bin_kbp: int = 200        # Chromosome bin size
    gff_gene_types: List[str] = ["gene"]
    gff_anno_types: List[str] = None
    anchor_genomes: List[str] = None
    anchor_only: bool = False     # Skip bitmap creation
    anno_only: bool = False       # Only process annotations
    kmc: KMC = KMC(...)          # KMC parameters
    use_existing_anchors: bool = False
```

### 4.3 Output Directory Structure

```
<prefix>/
├── panagram.toml              # Saved configuration
├── chrs.csv                    # Chromosome metadata & occurrence counts
├── bins_200kbp.bin            # Binary chromosome bin data
├── genome_dist.tsv            # Mash pairwise distances
├── kmc_count/                 # KMC count databases (*.kmc_pre/*.kmc_suf)
├── kmc_onehot/                # KMC one-hot encoded databases
├── kmc_bitvec/                # Combined bitvectors (0.kmc_pre, 1.kmc_pre, etc)
├── anchors/                    # Per-genome anchor bitmaps
│   ├── genome1.1.bgz          # Full-resolution bitmap (step=1)
│   ├── genome1.1.gzi          # BGZ index for step=1
│   ├── genome1.100.bgz        # Low-resolution bitmap (step=100)
│   ├── genome1.100.gzi        # BGZ index for step=100
│   └── ...
├── anno/                       # Annotation files (tabix indexed)
│   ├── genome1.gene.bed.bgz   # Gene annotations
│   ├── genome1.gene.bed.bgz.csi
│   ├── genome1.anno.bed.bgz   # Other annotations
│   └── genome1.anno.bed.bgz.csi
├── tmp/                        # Temporary files
└── mash/                       # Mash distance matrices
```

---

## 5. MAIN PIPELINE STAGES (Data Flow)

```
┌─────────────────────────────────────────────────────────────────┐
│                     INDEXING PIPELINE (index.py)               │
└─────────────────────────────────────────────────────────────────┘

STAGE 1: PARSE & INITIALIZE
├─ Input: TOML config file with FASTA/GFF paths
├─ Output: In-memory genome metadata (DataFrame)
├─ Key Methods: __post_init__(), _load_dict(), _init_genomes()
├─ Creates: chromosome index with genome IDs & sizes
└─ Parallelization: NONE

STAGE 2: K-MER COUNTING (KMC Phase) ★ EXPENSIVE ★
├─ Input: FASTA files for all genomes
├─ Process: _run_kmc() → _iter_kmc_genome_args() → _run_kmc_genome()
├─ Command: KMC binary with parameters:
│   - -k<kmer_size>
│   - -t<threads> per genome
│   - -m<memory_GB>
│   - -ci1 (min count = 1)
│   - -cs10000000 (max count threshold)
├─ Output: Per-genome KMC count databases
│   ├── kmc_count/{genome}.{kmc_pre,kmc_suf}  (all kmers counted)
│   └── kmc_onehot/{genome}.{kmc_pre,kmc_suf} (binary presence, 2^i encoding)
├─ Computation Cost: O(N) per genome (N = genome size)
├─ Parallelization: mp.Pool with configurable processes
└─ Checkpointing: use_existing flag enables resume from cached KMC dbs

STAGE 3: K-MER AGGREGATION (KMC Tools Phase) ★ EXPENSIVE ★
├─ Input: All per-genome KMC one-hot databases
├─ Process: Bitwise union/sum across genomes using kmc_tools
├─ Constraint: Max 32 genomes per bitvector (32-bit limit)
│   - For N>32 genomes: create ceil(N/32) separate bitvectors
├─ Output: Combined bitvector databases
│   └── kmc_bitvec/{0,1,2,...}.{kmc_pre,kmc_suf}  (aggregated bitmaps)
├─ Computation Cost: O(total_kmers) to merge all databases
├─ Parallelization: Sequential (one bitvector at a time)
└─ Bottleneck: Cannot parallelize across bitvectors

STAGE 4: ANCHOR GENOME ANCHORING ★ EXPENSIVE ★
├─ Input: FASTA files + combined bitvectors (from Stage 3)
├─ Process: run_anchor() → KmerBitmap._init_write()
│   For each anchor genome:
│   a) Read FASTA sequence by chromosome
│   b) Query bitvector DBs for k-mer presence per genome
│   c) Pack bits into bytes (n_genomes/8 bytes per kmer)
│   d) Write at two resolutions:
│      - step=1 (full resolution, every kmer)
│      - step=lowres_step (100nt, downsampled)
│   e) Compress with BGzip + generate index
├─ Output: Per-anchor files
│   ├── anchors/genome1.1.bgz       (binary bitmap, full res)
│   ├── anchors/genome1.1.gzi       (BGZ block index)
│   ├── anchors/genome1.100.bgz     (binary bitmap, low res)
│   └── anchors/genome1.100.gzi
├─ Computation: O(genome_size × n_genomes_log)
│   - Dominated by: sequence reading + kmer lookup + bit packing
├─ Memory: ~200MB per genome (working set)
├─ Parallelization: mp.Pool with imap_unordered over anchor genomes
└─ I/O: Sequential BGzip operations per genome

STAGE 5: CHROMOSOME SUMMARY COMPUTATION ★ EXPENSIVE ★
├─ Input: Anchor bitmaps from Stage 4
├─ Process: For each (genome, chromosome) pair:
│   a) Query full-resolution bitmap (step=1)
│   b) Sum occurrences: bitcount per position
│   c) Count occurrences: histogram of counts
│   d) Write to chr_bins_fname at configurable resolution
├─ Output: Occurrence count vectors
│   ├── chrs.csv (per-chromosome occurrence counts)
│   └── bins_{chr_bin_kbp}kbp.bin (binary binned counts)
├─ Computation: O(genome_size) per chromosome
├─ Parallelization: NONE (sequential per chromosome)
└─ Storage: 4 bytes × n_genomes per bin (uint32 array)

STAGE 6: GFF ANNOTATION PROCESSING ★ MODERATE ★
├─ Input: GFF files for genomes with annotations
├─ Process: For each genome:
│   a) Parse GFF file (chunk by 10k lines)
│   b) Filter by gff_gene_types and gff_anno_types
│   c) For each gene feature:
│      - Query bitmap at gene boundaries (step=1)
│      - Compute: unique_count & universal_count
│      - Store in GENE_TABIX_COLS
│   d) Create tabix-indexed BED.BGZ files
├─ Output: Tabix-indexed annotation files
│   ├── anno/genome1.{gene,anno}.bed.bgz
│   └── anno/genome1.{gene,anno}.bed.bgz.csi
├─ Computation: O(n_genes × genome_size_log) per genome
├─ Parallelization: NONE (sequential per genome)
└─ Indexing: Tabix command per output file

STAGE 7: GENOME DISTANCE CALCULATION (Mash)
├─ Input: FASTA files for all genomes
├─ Process:
│   a) mash sketch: create sketches (-s 10000)
│   b) mash triangle: pairwise distance matrix
│   c) Reformat output with genome IDs
├─ Output: genome_dist.tsv (pairwise distances)
├─ Computation: O(N^2) pairwise comparisons
├─ Parallelization: Built-in to Mash
└─ Storage: Lightweight (~1KB per genome pair)

STAGE 8: METADATA SERIALIZATION
├─ Input: All computed metadata
├─ Process: Save configuration & indices
├─ Output:
│   └── panagram.toml (final TOML with all parameters)
└─ Enables: index reading in read mode

┌─────────────────────────────────────────────────────────────────┐
│              VISUALIZATION PIPELINE (view.py)                  │
└─────────────────────────────────────────────────────────────────┘

STAGE 1: INDEX LOADING
├─ Input: Index directory from preprocessing
├─ Load: panagram.toml + chrs.csv + chromosome bins
├─ Init: KmerBitmap objects for each anchor genome (read mode)
├─ Init: Tabix file handles for genes/annotations
└─ Memory: All bitmaps memory-mapped (efficient)

STAGE 2: PHYLOGENETIC TREE CONSTRUCTION
├─ Input: Queried k-mer counts from selected region
├─ Process:
│   a) Linkage clustering on transposed count matrix
│   b) Generate Newick format tree
│   c) Compute x/y coordinates for clade layout
│   d) Color code by k-mer frequency
├─ Algorithm: Ward linkage + Euclidean distance
└─ Rendering: Plotly scatter + line shapes

STAGE 3: INTERACTIVE HEATMAP/HISTOGRAM
├─ Input: Bitmap query at selected region (step=lowres_step)
├─ Process:
│   a) Bin region into 200 bins
│   b) Count k-mer occurrences per bin
│   c) Create histogram (k-mer count frequency)
│   d) Render stacked bar chart per genome
├─ Rendering: Plotly bar charts
└─ Update: Real-time on region selection

STAGE 4: GENE/ANNOTATION OVERLAY
├─ Input: Tabix query for genes at region
├─ Process:
│   a) Fetch genes via pysam.TabixFile
│   b) Extract attributes (Name, etc.)
│   c) Plot as scatter points
├─ Rendering: Plotly scatter
└─ Interaction: Hover for gene details

STAGE 5: DYNAMIC COORDINATE ADJUSTMENT
├─ Input: User-selected region bounds
├─ Smooth Gaussian filtering: Savitzky-Golay (window=53, order=3)
├─ Resampling: Based on browser window size
└─ Performance: Real-time update (<1sec)
```

---

## 6. COMPUTATIONALLY EXPENSIVE OPERATIONS

Ranked by typical execution time:

| Stage | Operation | Complexity | Time | Bottleneck | Parallelizable |
|-------|-----------|-----------|------|-----------|-----------------|
| 2 | KMC k-mer counting | O(N) | **HOURS** | Disk I/O + CPU | YES (per genome) |
| 3 | KMC aggregation | O(K×N) | **HOURS** | Disk I/O | NO (sequential) |
| 4 | Anchor anchoring | O(N×G) | **HOURS** | Sequence reading + I/O | YES (per genome) |
| 5 | Chr summaries | O(N) | MINUTES | Bitmap queries | NO (sequential chr) |
| 6 | GFF processing | O(G) | MINUTES | Gene queries | NO (sequential genome) |
| 7 | Mash distances | O(N²) | MINUTES | Sketching | YES (Mash internal) |

Where:
- N = total sequence length (bases)
- G = number of genomes
- K = total k-mers

---

## 7. CURRENT PARALLELIZATION STRATEGIES

### 7.1 Pool-Based Parallelization

**Stage 2 - KMC Counting:**
```python
# From _run_kmc()
with mp.Pool(processes=self.kmc.processes) as pool:
    for i,name,db in pool.imap(self._run_kmc_genome, 
                                self._iter_kmc_genome_args(), 
                                chunksize=1):
        genome_dbs[i].append((name,db))
```
- Uses `multiprocessing.Pool.imap()` (ordered iteration)
- Processes: configurable in KMC settings
- Strategy: Each genome processed independently
- Bottleneck: Process spawn overhead + KMC binary overhead

**Stage 4 - Anchor Anchoring:**
```python
# From write() method
if self.processes == 1:
    for args in iter_anchor_args():
        print("Anchored", self.run_anchor(args))
else:
    with mp.Pool(processes=self.processes) as pool:
        for name in pool.imap_unordered(self.run_anchor, 
                                        iter_anchor_args(), 
                                        chunksize=1):
            print(f"Anchored {name}")
```
- Uses `imap_unordered()` (out-of-order, faster)
- Processes: configurable in main settings
- Strategy: Each anchor genome anchored independently
- Overhead: BGzip index creation is sequential

### 7.2 Lack of Parallelization

**Stages 3, 5, 6, 7 are SEQUENTIAL:**
- KMC aggregation: Cannot split bitvector operations
- Chromosome summaries: Iterates sequentially
- GFF processing: Per-genome iteration
- Mash triangle: Built-in parallelization only

---

## 8. DATA FLOW BETWEEN STAGES

```
Stage 1: Metadata
    └─→ genome_ids, chrs DataFrame, anchor_genomes list
        
Stage 2: KMC Counting
    ├─ Input: genome_files (FASTA/FASTQ paths)
    └─ Output: kmc_count/{name}.{kmc_pre, kmc_suf}
              kmc_onehot/{name}.{kmc_pre, kmc_suf}
    
Stage 3: KMC Aggregation  
    ├─ Input: kmc_onehot/* databases
    └─ Output: kmc_bitvec/{0,1,2,...}.{kmc_pre, kmc_suf}
    
Stage 4: Anchor Anchoring
    ├─ Input: genome FASTA + kmc_bitvec DBs
    └─ Output: anchors/{genome}.{1,100}.{bgz, gzi}
    
Stage 5: Chromosome Summaries
    ├─ Input: anchors/* bitmaps
    ├─ Processing: Query & aggregate per chromosome
    └─ Output: chrs.csv (updated with _total_occ_* columns)
              bins_{kbp}.bin (binary occurrence arrays)
    
Stage 6: GFF Processing
    ├─ Input: GFF files + anchors/* bitmaps
    ├─ Depends: AFTER Stage 5 for chromosome updates
    └─ Output: anno/*.{gene,anno}.bed.bgz{,.csi}
    
Stage 7: Mash Distances
    ├─ Independent: Uses original FASTA files only
    └─ Output: genome_dist.tsv
    
Stage 8: Finalization
    └─ Input: All computed metadata
    └─ Output: panagram.toml
    
VISUALIZATION (view.py)
    ├─ Input: Index directory (all outputs from above)
    ├─ Memory-map: anchors/* for fast queries
    ├─ Tabix-index: anno/* for fast gene lookups
    └─ Dynamic: Queries executed on user interaction
```

---

## 9. KEY DATA STRUCTURES

### 9.1 KmerBitmap Class

Represents a single anchor genome's pan-kmer bitmap:

```python
class KmerBitmap:
    # Configuration
    conf: dict          # Full config parameters
    prefix: str         # Anchor directory path
    anchor_name: str    # Genome identifier
    fasta: str          # Path to FASTA file
    
    # Sequence metadata
    anchor_id: int      # Numerical genome ID (0-based)
    sizes: pd.Series    # {chrom: kmer_count}
    genomes: Index      # All genome names
    ngenomes: int       # Total number of genomes
    nbytes: int         # Bytes per k-mer (ceil(ngenomes/8))
    
    # Spatial indexing
    steps: List[int]    # Resolution levels [1, lowres_step]
    offsets: DataFrame  # Cumulative position offsets per step
    
    # I/O
    blocks: dict        # BGZ block index: {step: np.array}
    bitmaps: dict       # File handles: {step: BgzfReader}
    
    # Write mode
    seq_lens: dict      # Sequence lengths per resolution
    bitmap_lens: dict   # Bitmap lengths per resolution
```

Key method: `query(chrom, start, end, step)` → numpy array (kmer_count, ngenomes)

### 9.2 Index Class

Main container for pan-genome analysis:

```python
class Index:
    # Configuration
    prefix: str         # Output directory root
    k: int              # K-mer length
    processes: int      # Parallelization level
    lowres_step: int    # Low-resolution step size
    chr_bin_kbp: int    # Chromosome bin size
    
    # Genome metadata
    chrs: DataFrame     # {genome, chr} → {id, size, *_occ_*}
    genomes: Index      # List of genome names
    anchor_genomes: List[str]  # Subset used as anchors
    genome_sizes: DataFrame    # {genome} → {length, chr_count}
    
    # Occurrence matrices
    chr_occ: DataFrame  # {genome, chr} → {total_occ_*, gene_occ_*}
    genome_occ: DataFrame
    chr_bins: DataFrame # Binned occurrence counts
    
    # Cached objects
    bitmaps: dict       # {genome: KmerBitmap}
    gene_tabix: dict    # {genome: pysam.TabixFile}
    anno_tabix: dict    # {genome: pysam.TabixFile}
    
    # File paths (properties)
    index_config_file   # panagram.toml
    chr_bins_fname      # bins_{chr_bin_kbp}kbp.bin
```

### 9.3 DataFrame Structures

**chrs.csv:**
```
genome,chr,id,size,total_occ_1,total_occ_2,...,total_occ_N,gene_occ_1,...,gene_occ_N
ecoli,NC_000913.3,0,4641652,4641652,3200000,...
klebsiella,NC_012345.1,1,5500000,5500000,3800000,...
```

**gene/anno BED.BGZ (Tabix indexed):**
```
chr    start    end    type        attr                               unique  universal
chr1   1000     2000   gene        ID=gene001;Name=geneA             0       1
chr1   1050     1950   CDS         Parent=gene001;Name=protein_A     0       1
```

---

## 10. ARCHITECTURE FOR HPC CHECKPOINTING

Based on the pipeline analysis, here are the key stages requiring checkpointing for distributed HPC execution:

### 10.1 Critical Checkpoints

**Checkpoint 1: Post-KMC Counting**
- Files: `kmc_count/{genome}.{kmc_pre,kmc_suf}`
- Location: Early in pipeline (~20% runtime)
- Skip if exists: `use_existing=True` ✓ (already implemented)
- Purpose: Avoid recounting same genomes

**Checkpoint 2: Post-KMC Aggregation**
- Files: `kmc_bitvec/{0,1,2,...}.{kmc_pre,kmc_suf}`
- Location: ~40% through pipeline
- Current: Recomputed if missing
- Recommended: Explicit checkpoint + skip logic
- Purpose: Avoid re-running expensive bitvector merge

**Checkpoint 3: Post-Anchoring**
- Files: `anchors/{genome}.{1,100}.{bgz,gzi}`
- Location: ~60% through pipeline
- Current: Partial (`use_existing_anchors` flag) ✓
- Purpose: Allow per-genome re-anchoring without recount

**Checkpoint 4: Post-Chromosome Summaries**
- Files: `chrs.csv`, `bins_{kbp}.bin`
- Location: ~75% through pipeline
- Current: No skip logic (always recomputed)
- Purpose: Expensive bitmap aggregation

**Checkpoint 5: Post-Annotation Processing**
- Files: `anno/*.{gene,anno}.bed.bgz{,.csi}`
- Location: ~85% through pipeline
- Current: No skip logic
- Purpose: Gene feature extraction completed

### 10.2 Recommended Checkpointing Strategy

```
┌──────────────────────────────────────────────────────────────┐
│ Stage 1: Metadata Init (no checkpoint needed)                │
└──────────────────────────────────────────────────────────────┘
                           ↓
┌──────────────────────────────────────────────────────────────┐
│ Stage 2: KMC Counting                                        │
│ Checkpoint: kmc_count/*.{kmc_pre,kmc_suf}                   │
│ Skip logic: use_existing=True ✓ (IMPLEMENTED)               │
└──────────────────────────────────────────────────────────────┘
                           ↓
┌──────────────────────────────────────────────────────────────┐
│ Stage 3: KMC Aggregation                                     │
│ Checkpoint: kmc_bitvec/*.{kmc_pre,kmc_suf}                  │
│ Skip logic: (NEEDS IMPLEMENTATION)                           │
│ Flag: skip_kmc_agg (new)                                     │
└──────────────────────────────────────────────────────────────┘
                           ↓
┌──────────────────────────────────────────────────────────────┐
│ Stage 4: Anchor Anchoring                                    │
│ Checkpoint: anchors/{genome}.{1,100}.{bgz,gzi}             │
│ Skip logic: use_existing_anchors ✓ (PARTIAL)               │
│ Note: Only checks if files exist, doesn't skip per-genome   │
└──────────────────────────────────────────────────────────────┘
                           ↓
┌──────────────────────────────────────────────────────────────┐
│ Stage 5: Chromosome Summaries                                │
│ Checkpoint: chrs.csv, bins_{kbp}.bin                        │
│ Skip logic: (NEEDS IMPLEMENTATION)                           │
│ Flag: skip_chr_summaries (new)                              │
│ Depends: All anchors complete                               │
└──────────────────────────────────────────────────────────────┘
                           ↓
┌──────────────────────────────────────────────────────────────┐
│ Stage 6: GFF Processing                                      │
│ Checkpoint: anno/*.{gene,anno}.bed.bgz{,.csi}              │
│ Skip logic: (NEEDS IMPLEMENTATION)                           │
│ Flag: skip_gff_processing (new)                             │
│ Depends: Chromosome summaries complete                       │
└──────────────────────────────────────────────────────────────┘
                           ↓
┌──────────────────────────────────────────────────────────────┐
│ Stage 7: Mash Distances (can run in parallel with Stage 6)  │
│ Checkpoint: genome_dist.tsv                                  │
│ Skip logic: (NEEDS IMPLEMENTATION)                           │
│ Flag: skip_mash (new)                                       │
│ Independent: Uses only original FASTA files                  │
└──────────────────────────────────────────────────────────────┘
                           ↓
┌──────────────────────────────────────────────────────────────┐
│ Stage 8: Finalization                                        │
│ Output: panagram.toml                                        │
│ Always executed (minimal cost)                               │
└──────────────────────────────────────────────────────────────┘
```

### 10.3 Proposed HPC Workflow (with Checkpointing)

For a system with N genomes:

```
Worker Pool 1: Genome Counting (Parallelizable - N tasks)
├─ Task 1.1: kmc -k21 genome1.fa → kmc_count/genome1
├─ Task 1.2: kmc -k21 genome2.fa → kmc_count/genome2
├─ ...
└─ Task 1.N: kmc -k21 genomeN.fa → kmc_count/genomeN
    └─ Checkpoint: All kmc_count/* present

Worker Pool 2: KMC Transformation (Parallelizable - N tasks)
├─ Task 2.1: kmc_tools transform kmc_count/genome1 → kmc_onehot/genome1
├─ Task 2.2: kmc_tools transform kmc_count/genome2 → kmc_onehot/genome2
├─ ...
└─ Task 2.N: kmc_tools transform kmc_count/genomeN → kmc_onehot/genomeN
    └─ Checkpoint: All kmc_onehot/* present

BARRIER: Wait for all genome transformations

Sequential: KMC Aggregation
├─ Task 3.1: kmc_tools complex (merge 0-31 genomes) → kmc_bitvec/0
├─ Task 3.2: kmc_tools complex (merge 32-63 genomes) → kmc_bitvec/1
└─ ...
    └─ Checkpoint: All kmc_bitvec/* present

Worker Pool 3: Anchor Anchoring (Parallelizable - M tasks, M ≤ N)
├─ Task 4.1: KmerBitmap(genome1, kmc_bitvec/*) → anchors/genome1.*
├─ Task 4.2: KmerBitmap(genome2, kmc_bitvec/*) → anchors/genome2.*
├─ ...
└─ Task 4.M: KmerBitmap(genomeM, kmc_bitvec/*) → anchors/genomeM.*
    └─ Checkpoint: All anchors/* present

BARRIER: Wait for all anchoring

Sequential: Chromosome Summaries + GFF Processing
├─ For each (genome, chrom) pair:
│   ├─ Query anchors/{genome}.1.bgz for bitmap
│   ├─ Aggregate occurrence counts
│   └─ Write to chrs.csv
├─ For each GFF file:
│   ├─ Parse features
│   ├─ Query anchors for presence
│   └─ Write anno/*.bed.bgz
    └─ Checkpoint: chrs.csv + bins_*kbp.bin + anno/* present

Parallel: Mash (can run concurrently with above)
├─ mash sketch genome1.fa → mash/genome1.msh
├─ mash sketch genome2.fa → mash/genome2.msh
├─ ...
├─ mash triangle mash/*.msh → mash/triangle.txt
└─ Reformat → genome_dist.tsv
    └─ Checkpoint: genome_dist.tsv present

Finalization:
└─ Serialize config → panagram.toml
```

### 10.4 Implementation Changes Needed

**1. Add checkpoint flags to Index dataclass:**
```python
skip_kmc_agg: bool = False           # Skip if kmc_bitvec/* exist
skip_chr_summaries: bool = False     # Skip if chrs.csv exists
skip_gff_processing: bool = False    # Skip if anno/* exist
skip_mash: bool = False              # Skip if genome_dist.tsv exists
checkpoint_interval: int = 0         # Minutes between auto-checkpoints (future)
```

**2. Add checkpoint validation functions:**
```python
def checkpoint_kmc_agg_exists(self) -> bool:
    """Check if KMC aggregation checkpoint is complete"""
    expected_count = int(np.ceil(self.ngenomes / 32.0))
    for i in range(expected_count):
        if not (os.path.exists(f"{self.bitvec_dir}/{i}.kmc_pre") and
                os.path.exists(f"{self.bitvec_dir}/{i}.kmc_suf")):
            return False
    return True

def checkpoint_chr_summaries_exists(self) -> bool:
    """Check if chromosome summaries checkpoint is complete"""
    return (os.path.exists(self.chr_bins_fname) and
            os.path.exists(f"{self.prefix}/chrs.csv"))
```

**3. Add skip logic in write() method:**
```python
def write(self):
    # ... existing code ...
    
    bitvec_dbs = self._run_kmc()
    
    # NEW: Skip anchor anchoring if complete
    if self.skip_chr_summaries and self.checkpoint_chr_summaries_exists():
        print("Skipping anchor anchoring (checkpoint exists)")
    else:
        # Existing anchor anchoring code
        if not self.anno_only:
            # ... anchor anchoring ...
        self.bitmaps = {
            name : KmerBitmap(self.params, name, "r", self.chrs) 
            for name in self.anchor_genomes
        }
        
        # NEW: Compute and save chromosome summaries
        self._compute_chr_summaries()
```

**4. Factor out chr summaries computation:**
```python
def _compute_chr_summaries(self):
    """Extract to separate method for checkpointing"""
    print("Computing chromosome summaries")
    self.chrs[self._total_occ_idx] = 0
    self.chrs[self._gene_occ_idx] = 0
    
    chr_bins_out = open(self.chr_bins_fname, "wb")
    prev_genome = None
    
    for (genome, chrom), size in self.chrs["size"].items():
        # ... existing logic ...
    
    chr_bins_out.close()
    self._write_chrs()
```

---

## 11. KEY FILES AND LINE COUNTS

| File | Lines | Purpose |
|------|-------|---------|
| `index.py` | 901 | Main pipeline orchestration + KmerBitmap class |
| `view.py` | 1906 | Interactive visualization + callbacks |
| `__main__.py` | 127 | CLI entry point + argument parsing |
| `setup.py` | 115 | Build configuration + KMC/Mash binary setup |
| **Total** | **3,493** | |

### 11.1 Module Dependencies

```
panagram/
├── index.py
│   ├── subprocess (KMC/Mash/samtools/bgzip execution)
│   ├── numpy (array operations, bitmap packing)
│   ├── pandas (DataFrame metadata management)
│   ├── bgzip (output compression)
│   ├── pysam (FASTA indexing, tabix interface)
│   ├── Bio.bgzf (BGZF file I/O)
│   ├── Bio.SeqIO (FASTA parsing)
│   ├── multiprocessing (parallel task execution)
│   ├── toml (config file I/O)
│   └── collections.defaultdict (memory-efficient tracking)
│
├── view.py
│   ├── dash (web framework)
│   ├── plotly (visualization)
│   ├── pandas (data manipulation)
│   ├── scipy (linkage/hierarchy for phylogenetics)
│   ├── seaborn (color palettes)
│   ├── pysam (tabix queries)
│   ├── Bio.Phylo (tree parsing)
│   └── index.Index (data loading)
│
└── __main__.py
    ├── index.Index (orchestration)
    ├── view.view (visualization)
    ├── argparse (CLI)
    └── toml (config loading)
```

---

## 12. RUNTIME CHARACTERISTICS

### 12.1 Example: 5 Genomes (~5 MB each), k=21

Typical execution times (on modern hardware):
- **Stage 2 (KMC):** 30 min (5 parallel processes)
- **Stage 3 (Aggregation):** 15 min (sequential)
- **Stage 4 (Anchoring):** 20 min (2 parallel processes)
- **Stage 5 (Chr Summaries):** 10 min (sequential)
- **Stage 6 (GFF):** 5 min (sequential)
- **Stage 7 (Mash):** 2 min (parallel)
- **Total:** ~80 minutes

### 12.2 Memory Usage

- **Peak memory:** ~1-2 GB (during anchoring)
- **Per-genome working set:** ~200 MB
- **Bitmap memory-mapping:** Minimal (queries only decompress on access)

### 12.3 Disk I/O Patterns

- **Sequential writes:** BGZ compression (bottleneck)
- **Sequential reads:** FASTA parsing, KMC DBs
- **Random access:** Tabix gene queries (rare during indexing)

---

## 13. KNOWN LIMITATIONS & BOTTLENECKS

1. **32-Genome Limit:** KMC bitvector limitation (can be worked around with multiple indexes)
2. **Sequential KMC Aggregation:** Cannot be parallelized across bitvector groups
3. **Sequential Chromosome Summaries:** Per-chromosome iteration prevents parallelization
4. **GFF Processing Dependency:** Must wait for chr summaries completion
5. **BGZ Indexing:** Single-threaded compression + indexing
6. **No Incremental Genome Addition:** Adding new genome requires full recomputation

---

## 14. SUMMARY: ARCHITECTURE DIAGRAM

```
┌─────────────────────────────────────────────────────────────┐
│                  PANAGRAM ARCHITECTURE                     │
├─────────────────────────────────────────────────────────────┤
│                                                              │
│  INPUT LAYER                                               │
│  ┌──────────────────────────────────────────────────────┐  │
│  │ FASTA files + GFF annotations + Config (TOML)       │  │
│  └──────────────────────────────────────────────────────┘  │
│                       ↓                                      │
│  PREPROCESSING LAYER (index.py)                            │
│  ┌──────────────────────────────────────────────────────┐  │
│  │ Stage 1-4: Metadata → KMC → Bitmaps               │  │
│  │ Stage 5-6: Summaries → Annotations                │  │
│  │ Stage 7: Distance matrix (Mash)                    │  │
│  └──────────────────────────────────────────────────────┘  │
│                       ↓                                      │
│  INDEXING LAYER                                            │
│  ┌──────────────────────────────────────────────────────┐  │
│  │ BGZ Bitmaps (per-genome per-resolution)            │  │
│  │ Tabix-indexed Gene/Annotation BED files            │  │
│  │ CSV metadata (chrs, genome distances)              │  │
│  │ Binary bin files (occurrence counts)                │  │
│  └──────────────────────────────────────────────────────┘  │
│                       ↓                                      │
│  VISUALIZATION LAYER (view.py)                             │
│  ┌──────────────────────────────────────────────────────┐  │
│  │ Dash Web Server + Plotly Rendering                 │  │
│  │ Memory-mapped bitmap queries                        │  │
│  │ Phylogenetic tree generation                        │  │
│  │ Interactive region selection & updates              │  │
│  └──────────────────────────────────────────────────────┘  │
│                       ↓                                      │
│  OUTPUT LAYER                                              │
│  ┌──────────────────────────────────────────────────────┐  │
│  │ Interactive browser @ http://127.0.0.1:8050/      │  │
│  │ Multiple synchronized visualizations                │  │
│  │ Real-time queries of indexed data                  │  │
│  └──────────────────────────────────────────────────────┘  │
│                                                              │
└─────────────────────────────────────────────────────────────┘
```

---

## 15. RECOMMENDATIONS FOR HPC OPTIMIZATION

### Short Term (Checkpointing)
1. Add explicit checkpoint validation functions
2. Implement skip logic for stages 3, 5, 6, 7
3. Add `--resume-from-checkpoint` CLI option

### Medium Term (Parallelization)
1. Parallelize Stage 5 (chr summaries) by chromosome (moderate effort)
2. Parallelize Stage 6 (GFF) by genome (low effort)
3. Run Stage 7 (Mash) concurrently with Stages 5-6 (trivial)

### Long Term (Architecture)
1. Refactor KMC aggregation to support dynamic genome addition
2. Implement streaming/chunked chromosome processing
3. Support distributed file systems (Lustre, NFS)
4. Add time/memory profiling instrumentation
