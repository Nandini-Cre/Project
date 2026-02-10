flowchart LR
  EB[EventBridge Rule<br/>Daily schedule] --> L[Lambda Function<br/>Deletes old snapshots]

  subgraph VPC[VPC]
    subgraph Public[Public Subnet]
      IGW[Internet Gateway]
      NAT[NAT Gateway]
    end
    subgraph Private[Private Subnet]
      L
    end
    Private --> NAT --> IGW
  end

  L --> EC2[(EC2 API<br/>DescribeSnapshots/DeleteSnapshot)]
  L --> CW[(CloudWatch Logs)]
  L --> IAM[(IAM Role + Policies)]
