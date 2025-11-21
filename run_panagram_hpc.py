#!/usr/bin/env python3
"""
Panagram HPC wrapper with checkpoint/resume support.

Usage:
    python run_panagram_hpc.py config.toml           # Fresh run
    python run_panagram_hpc.py config.toml --resume  # Resume from checkpoints
"""

import sys
import argparse

def main():
    parser = argparse.ArgumentParser(description='Panagram HPC with checkpointing')
    parser.add_argument('config', help='Path to config.toml file')
    parser.add_argument('--resume', action='store_true',
                        help='Resume from checkpoints (skip completed stages)')
    args = parser.parse_args()

    from panagram.index import Index

    idx = Index(input=args.config)

    if args.resume:
        idx.resume = True

    idx.run()
    print("Panagram completed successfully!")

if __name__ == '__main__':
    main()
